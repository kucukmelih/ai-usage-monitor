"""Köprü testleri. Geçici klasörlerde çalışır; gerçek ayarlara ve modellere dokunmaz."""
import json, os, subprocess, sys, tempfile, unittest
from unittest import mock

TMP = os.path.realpath(tempfile.mkdtemp())
os.environ.update(EKIP_DATA=TMP + "/data dir", EKIP_CLAUDE_HOME=TMP + "/claude",
                  EKIP_CLAUDE_JSON=TMP + "/claude.json", EKIP_CODEX_HOME=TMP + "/codex")
os.environ.pop("AIUSAGE_WORKER", None)
ROOT = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
SCRIPT = ROOT + "/Bridge/ekip.py"
sys.path.insert(0, ROOT + "/Bridge")
sys.dont_write_bytecode = True
import ekip

LUNA = {"tool": "codex", "model": "gpt-6-luna", "effort": "medium"}
TOML = '# note\nmodel = "gpt-6.1-terra"\nmodel_reasoning_effort = "medium"\n\n[x]\nmodel = "keep"\n'
OTHER = {"hooks": [{"type": "command", "command": "other"}]}


def roles(**kw):
    ekip.write(ekip.ROLES, json.dumps(dict({"enabled": True, "claude": {"coder": LUNA},
                                            "codex": {"coder": LUNA}}, **kw)))


def hook(event, harness="claude", env=None, **kw):
    data = dict({"hook_event_name": event, "session_id": "s1", "cwd": TMP}, **kw)
    out = subprocess.run([sys.executable, SCRIPT, "hook", harness], input=json.dumps(data),
                         stdout=subprocess.PIPE, text=True, env=dict(os.environ, **(env or {})))
    assert out.returncode == 0
    return json.loads(out.stdout)["hookSpecificOutput"] if out.stdout else None


def rpc(*messages, env=None):
    out = subprocess.run([sys.executable, SCRIPT, "serve", "claude"], text=True,
                         input="".join(json.dumps(dict(m, jsonrpc="2.0")) + "\n" for m in messages),
                         stdout=subprocess.PIPE, env=dict(os.environ, **(env or {})))
    return [json.loads(l) for l in out.stdout.splitlines()]


class Hooks(unittest.TestCase):
    def setUp(self):
        roles()
        self.edit = dict(tool_name="Edit", tool_input={"file_path": "/a/b.swift"})

    def test_old_chat_is_untouched(self):
        self.assertIsNone(hook("PreToolUse", session_id="old", **self.edit))

    def test_brain_flow(self):
        self.assertIn("gpt-6-luna medium", hook("SessionStart")["additionalContext"])
        self.assertEqual(hook("PreToolUse", **self.edit)["permissionDecision"], "deny")
        self.assertIsNone(hook("PreToolUse", tool_name="Write", tool_input={"file_path": "N.md"}))
        self.assertIsNone(hook("PreToolUse", tool_name="Bash", tool_input={"command": "ls"}))
        hook("UserPromptSubmit", prompt="Bunu KENDİN YAP".replace("İ", "i"))
        self.assertIsNone(hook("PreToolUse", **self.edit))
        hook("UserPromptSubmit", prompt="sıradaki")
        self.assertEqual(hook("PreToolUse", **self.edit)["permissionDecision"], "deny")
        roles(enabled=False)
        self.assertIsNone(hook("PreToolUse", **self.edit))

    def test_own_uppercase_turkish(self):
        hook("SessionStart")
        self.assertIsNotNone(hook("UserPromptSubmit", prompt="KENDİN YAP"))

    def test_patch(self):
        hook("SessionStart", "codex")
        p = "*** Begin Patch\n*** Update File: %s\n*** End Patch"
        for name, denied in (("a.py", True), ("a.md", False)):
            r = hook("PreToolUse", "codex", tool_name="apply_patch", tool_input={"command": p % name})
            self.assertEqual(bool(r), denied)

    def test_plan_mode(self):
        hook("SessionStart")
        call = dict(tool_name="mcp__ekip__kodla", tool_input={})
        self.assertEqual(hook("PreToolUse", permission_mode="plan", **call)["permissionDecision"], "deny")
        self.assertIsNone(hook("PreToolUse", permission_mode="default", **call))

    def test_off_excluded_and_worker(self):
        self.assertIsNone(hook("SessionStart", env={"AIUSAGE_WORKER": "1"}))
        roles(excluded=[TMP])
        self.assertIsNone(hook("SessionStart"))
        roles(enabled=False)
        self.assertIsNone(hook("SessionStart"))


class Server(unittest.TestCase):
    def test_tools(self):
        roles()
        ask = [{"id": 1, "method": "initialize", "params": {}}, {"method": "notifications/initialized"},
               {"id": 2, "method": "tools/list"}]
        self.assertEqual([t["name"] for t in rpc(*ask)[1]["result"]["tools"]], ["kodla", "incele"])
        self.assertEqual(rpc(*ask, env={"AIUSAGE_WORKER": "1"})[1]["result"]["tools"], [])
        roles(enabled=False)
        self.assertEqual(rpc(*ask)[1]["result"]["tools"], [])

    def test_local(self):
        ask = [{"id": 1, "method": "tools/list"}]
        names = lambda: [t["name"] for t in rpc(*ask)[0]["result"]["tools"]]
        roles(enabled=False, local=True)
        self.assertEqual(names(), ["yerel"])
        roles(local=True)
        self.assertEqual(names(), ["kodla", "incele", "yerel"])
        fake = TMP + "/fake.mjs"
        ekip.write(fake, 'import {readFileSync as r} from "node:fs"; const q=JSON.parse(r(0,"utf8"));'
                         'console.log(JSON.stringify(q.gorev==="x"?{text:"tamam"}:{error:"kapalı"}))')
        with mock.patch.object(ekip, "LOCAL", fake):
            cancel = ekip.threading.Event()
            self.assertEqual(ekip.ask_local({"gorev": "x"}, cancel), ("tamam", False))
            with self.assertRaisesRegex(ekip.Problem, "kapalı"):
                ekip.ask_local({"gorev": "y"}, cancel)
            roles()
            with self.assertRaises(ekip.Problem):
                ekip.ask_local({"gorev": "x"}, cancel)

    def test_guards(self):
        roles()
        cancel = ekip.threading.Event()
        for name, args in (("kodla", {"klasor": ekip.HOME, "gorev": "x"}),
                           ("kodla", {"klasor": "/", "gorev": "x"}),
                           ("kodla", {"klasor": "rel", "gorev": "x"}),
                           ("kodla", {"klasor": TMP, "gorev": " "}),
                           ("kodla", {"klasor": TMP, "gorev": "x", "devam": "claude:" + "a" * 20}),
                           ("kodla", {"klasor": TMP, "gorev": "x", "devam": "codex:--yolo"}),
                           ("incele", {"klasor": TMP, "gorev": "x"})):
            with self.assertRaises(ekip.Problem):
                ekip.run("claude", name, args, cancel)

    def fake(self, body):
        path = TMP + "/fake"
        ekip.write(path, "#!/bin/sh\ncat >/dev/null\n" + body)
        os.chmod(path, 0o755)
        return mock.patch.object(ekip, "binary", lambda _: path)

    def test_run_lock_and_cancel(self):
        roles()
        args = {"klasor": TMP, "gorev": "x"}
        done = '''echo '{"type":"thread.started","thread_id":"abc"}'
echo '{"type":"item.completed","item":{"type":"agent_message","text":"tamam"}}'
echo '{"type":"turn.completed","usage":{"input_tokens":5,"output_tokens":2}}'
'''
        with self.fake(done):
            text, failed = ekip.run("claude", "kodla", args, ekip.threading.Event())
            self.assertFalse(failed)
            self.assertIn("tamam", text)
            self.assertIn("7 token", text)
            self.assertIn("codex:abc", text)
            with ekip.exclusive(TMP), self.assertRaises(ekip.Problem):
                ekip.run("claude", "kodla", args, ekip.threading.Event())
        with self.fake("sleep 30"):
            cancel = ekip.threading.Event()
            ekip.threading.Timer(0.5, cancel.set).start()
            start = ekip.time.time()
            self.assertTrue(ekip.run("claude", "kodla", args, cancel)[1])
            self.assertLess(ekip.time.time() - start, 8)
        with self.fake("echo bozuk >&2; exit 3"):
            self.assertIn("bozuk", ekip.run("claude", "kodla", args, ekip.threading.Event())[0])


class Install(unittest.TestCase):
    def test_round_trip(self):
        settings = {"model": "opus", "hooks": {"SessionStart": [OTHER]},
                    "modelSettings": {"m": {"effortLevel": "low"}}}
        os.makedirs(ekip.CLAUDE_HOME, exist_ok=True)
        os.makedirs(ekip.CODEX_HOME, exist_ok=True)
        files = {ekip.CLAUDE_HOME + "/settings.json": json.dumps(settings, indent=2) + "\n",
                 ekip.CODEX_HOME + "/hooks.json": json.dumps({"hooks": {"SessionStart": [OTHER]}}, indent=2) + "\n",
                 ekip.CODEX_HOME + "/config.toml": TOML}
        for p, t in files.items():
            ekip.write(p, t)
        read = lambda p: open(p, encoding="utf-8").read()
        with mock.patch.object(ekip, "register_claude"):
            brain = {"tool": "claude", "model": "m", "effort": "high"}
            top = {"tool": "codex", "model": "gpt-6.3-astra", "effort": "xhigh"}
            roles(claude={"coder": LUNA, "brain": brain}, codex={"coder": LUNA, "brain": top})
            ekip.apply()
            first = {p: read(p) for p in files}
            ekip.apply()
            self.assertEqual(first, {p: read(p) for p in files})
            s = json.loads(first[ekip.CLAUDE_HOME + "/settings.json"])
            self.assertEqual((s["model"], s["modelSettings"]["m"]["effortLevel"]), ("m", "high"))
            self.assertEqual(s["hooks"]["SessionStart"][0], OTHER)
            t = first[ekip.CODEX_HOME + "/config.toml"]
            self.assertIn('model = "gpt-6.3-astra"\nmodel_reasoning_effort = "xhigh"', t)
            self.assertIn('model = "keep"', t)
            self.assertEqual(t.count("[mcp_servers.ekip]"), 1)
            roles(enabled=False)
            ekip.apply()
            self.assertIn('model = "gpt-6.1-terra"', read(ekip.CODEX_HOME + "/config.toml"))
            ekip.apply(remove=True)
        for p, t in files.items():
            if p.endswith("json"):
                self.assertEqual(json.loads(read(p)), json.loads(t))
            else:
                self.assertEqual(read(p), t)


if __name__ == "__main__":
    unittest.main()
