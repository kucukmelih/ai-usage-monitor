#!/usr/bin/env python3
"""Ekip köprüsü: Claude Code ve Codex'in birbirine (veya kendi alt modeline) iş vermesini sağlar.

  ekip.py serve claude|codex   stdio MCP sunucusu (işi veren aracın adıyla)
  ekip.py hook claude|codex    SessionStart / UserPromptSubmit / PreToolUse kancası
  ekip.py apply                roles.json'daki seçimleri kurar ve uygular
  ekip.py uninstall            kullanıcı ayarlarından bağlantıyı kaldırır

Yalnızca standart kütüphane kullanır; macOS'un Python 3.9'u ile çalışır.
"""
import contextlib
import fcntl
import glob
import hashlib
import json
import os
import re
import shutil
import signal
import subprocess
import sys
import tempfile
import threading
import time

HOME = os.path.expanduser("~")
DATA = os.environ.get("EKIP_DATA") or HOME + "/Library/Application Support/AI Usage Monitor"
CLAUDE_HOME = os.environ.get("EKIP_CLAUDE_HOME") or HOME + "/.claude"
CLAUDE_JSON = os.environ.get("EKIP_CLAUDE_JSON") or HOME + "/.claude.json"
CODEX_HOME = os.environ.get("EKIP_CODEX_HOME") or HOME + "/.codex"
ROLES = DATA + "/roles.json"
SESSIONS = DATA + "/sessions"
JOBS = DATA + "/jobs.jsonl"
INSTALLED = DATA + "/ekip.py"
PYTHON = "/usr/bin/python3"
WORKER = "AIUSAGE_WORKER"
# LocalLLM/servis/qwen4.mjs, "kur" komutuyla buraya kopyalanır.
LOCAL = os.environ.get("EKIP_LOCAL") or HOME + "/.localllm/qwen4/qwen4.mjs"
TIMEOUT = 45 * 60
DIFF_LIMIT = 60_000
EDIT_TOOLS = {"Edit", "Write", "MultiEdit", "NotebookEdit", "apply_patch"}
NAMES = {"claude": "Claude", "codex": "Codex"}


class Problem(Exception):
    pass


def load(path, default):
    try:
        with open(path, encoding="utf-8") as f:
            return json.load(f)
    except FileNotFoundError:
        return default


def write(path, text):
    """Atomic replace that keeps the file's mode and follows symlinks."""
    path = os.path.realpath(path)
    os.makedirs(os.path.dirname(path), exist_ok=True)
    fd, tmp = tempfile.mkstemp(dir=os.path.dirname(path))
    try:
        with os.fdopen(fd, "w", encoding="utf-8") as f:
            f.write(text)
        if os.path.exists(path):
            shutil.copymode(path, tmp)
        os.replace(tmp, path)
    except BaseException:
        os.unlink(tmp)
        raise


def dump(value):
    return json.dumps(value, ensure_ascii=False, indent=2) + "\n"


def roles():
    try:
        return load(ROLES, {})
    except ValueError:
        return {}


def excluded(config, folder):
    folder = os.path.realpath(folder)
    for item in config.get("excluded") or []:
        root = os.path.realpath(os.path.expanduser(item))
        if folder == root or folder.startswith(root.rstrip("/") + "/"):
            return True
    return False


def role(config, harness, name):
    value = (config.get(harness) or {}).get(name)
    return value if value and value.get("tool") in NAMES and value.get("model") else None


# MARK: Workers


def version(path):
    return [int(n) for n in re.findall(r"\d+", path.split("/extensions/")[-1].split("/")[0])]


def binary(tool):
    pattern = {
        "claude": "anthropic.claude-code-*/resources/native-binary/claude",
        "codex": "openai.chatgpt-*/bin/*/codex",
    }[tool]
    found = [p for p in glob.glob(HOME + "/.vscode/extensions/" + pattern) if os.access(p, os.X_OK)]
    if found:
        return max(found, key=version)
    path = shutil.which(tool, path=HOME + "/.local/bin:/opt/homebrew/bin:/usr/local/bin")
    if not path:
        raise Problem(NAMES[tool] + " bulunamadı. VS Code eklentisi kurulu mu?")
    return path


def command(worker, folder, writes, thread):
    tool, model, effort = worker["tool"], worker["model"], worker.get("effort")
    if tool == "codex":
        args = [binary(tool), "exec"]
        if thread:
            args += ["resume"]
        # User config, hooks and MCP servers are left out: fewer tokens and no recursion.
        args += ["--json", "--skip-git-repo-check", "--ignore-user-config", "--disable", "hooks"]
        args += ["-m", model]
        if effort:
            args += ["--effort", effort]
        args += ["-c", 'sandbox_mode="%s"' % ("workspace-write" if writes else "read-only")]
        args += ["-c", 'approval_policy="never"']
        return args + ([thread] if thread else []) + ["-"]
    args = [binary(tool), "-p", "--output-format", "json", "--model", model]
    if effort:
        args += ["--effort", effort]
    args += ["--setting-sources", "project,local", "--strict-mcp-config"]
    if writes:
        sandbox = {
            "enabled": True,
            "failIfUnavailable": True,
            "autoAllowBashIfSandboxed": True,
            "allowUnsandboxedCommands": False,
        }
        args += ["--permission-mode", "acceptEdits", "--allowedTools", "Bash"]
        args += ["--settings", json.dumps({"sandbox": sandbox})]
    else:
        args += ["--tools", "Read,Grep,Glob"]
    return args + (["--resume", thread] if thread else [])


def parse(tool, output):
    """Returns (answer, thread, tokens, error)."""
    if tool == "claude":
        for line in reversed(output.splitlines()):
            try:
                data = json.loads(line)
            except ValueError:
                continue
            if isinstance(data, dict) and data.get("type") == "result":
                u = data.get("usage") or {}
                tokens = sum(
                    u.get(k) or 0
                    for k in ("input_tokens", "cache_creation_input_tokens",
                              "cache_read_input_tokens", "output_tokens"))
                text = data.get("result") or ""
                error = (text or data.get("subtype") or "hata") if data.get("is_error") else None
                return text, data.get("session_id"), tokens, error
        return "", None, 0, None
    answer, thread, tokens, error = "", None, 0, None
    for line in output.splitlines():
        try:
            event = json.loads(line)
        except ValueError:
            continue
        if not isinstance(event, dict):
            continue
        kind = event.get("type")
        if kind == "thread.started":
            thread = event.get("thread_id")
        elif kind == "item.completed" and (event.get("item") or {}).get("type") == "agent_message":
            answer = event["item"].get("text") or answer
        elif kind == "turn.completed":
            u = event.get("usage") or {}
            tokens += (u.get("input_tokens") or 0) + (u.get("output_tokens") or 0)
            error = None
        elif kind in ("turn.failed", "error"):
            detail = event.get("error") or event
            error = detail.get("message") if isinstance(detail, dict) else str(detail)
            error = error or "hata"
    return answer, thread, tokens, error


def stop(process):
    with contextlib.suppress(ProcessLookupError, PermissionError):
        os.killpg(process.pid, signal.SIGTERM)
    try:
        process.wait(5)
    except subprocess.TimeoutExpired:
        with contextlib.suppress(ProcessLookupError, PermissionError):
            os.killpg(process.pid, signal.SIGKILL)


def execute(worker, folder, prompt, writes, thread, cancel):
    env = {k: v for k, v in os.environ.items()
           if not k.startswith(("CLAUDECODE", "CLAUDE_CODE_", "CODEX_"))
           or k in ("CODEX_HOME", "CLAUDE_CODE_OAUTH_TOKEN")}
    env[WORKER] = "1"
    env["PATH"] = ":".join([HOME + "/.local/bin", "/opt/homebrew/bin", "/usr/local/bin",
                            env.get("PATH") or "/usr/bin:/bin:/usr/sbin:/sbin"])
    with tempfile.TemporaryFile() as out, tempfile.TemporaryFile() as err, \
            tempfile.TemporaryFile() as source:
        source.write(prompt.encode())
        source.seek(0)
        process = subprocess.Popen(
            command(worker, folder, writes, thread), cwd=folder, env=env,
            stdin=source, stdout=out, stderr=err, start_new_session=True)
        end = time.time() + TIMEOUT
        reason = None
        try:
            while process.poll() is None:
                if cancel.wait(0.3):
                    reason = "İş iptal edildi."
                elif time.time() > end:
                    reason = "İş %d dakikada bitmediği için durduruldu." % (TIMEOUT // 60)
                if reason:
                    break
        finally:
            if process.poll() is None:
                stop(process)
        out.seek(0)
        err.seek(0)
        output = out.read().decode(errors="replace")
        errors = err.read().decode(errors="replace").strip()
    answer, new, tokens, error = parse(worker["tool"], output)
    if not reason and (error or process.returncode or not answer):
        reason = error or errors[-800:] or "Alt model yanıt vermedi."
    return answer, new or thread, tokens, reason


def git(folder, *args):
    result = subprocess.run(
        ["git", "-C", folder, "-c", "core.quotepath=false", *args],
        stdout=subprocess.PIPE, stderr=subprocess.DEVNULL)
    return result.stdout.decode(errors="replace").rstrip() if result.returncode == 0 else ""


def log(entry):
    os.makedirs(DATA, exist_ok=True)
    with open(JOBS, "a", encoding="utf-8") as f:
        f.write(json.dumps(entry, ensure_ascii=False) + "\n")


@contextlib.contextmanager
def exclusive(folder):
    """One writer per folder, across every open chat."""
    root = git(folder, "rev-parse", "--show-toplevel") or folder
    os.makedirs(DATA + "/locks", exist_ok=True)
    name = hashlib.sha256(root.encode()).hexdigest()[:24]
    with open(DATA + "/locks/" + name, "w") as f:
        try:
            fcntl.flock(f, fcntl.LOCK_EX | fcntl.LOCK_NB)
        except BlockingIOError:
            raise Problem("Bu projede başka bir kodlama işi sürüyor. Bitmesini bekle.")
        yield


CODER = """Sen kodlayıcısın. Aşağıdaki iş tarifini bu klasörde uygula.
- Yalnızca istenen değişikliği yap; plan dışına çıkma, commit atma.
- İlgili derleme veya testleri çalıştır.
- Bitince en çok 12 satırlık özet yaz: ne değişti, test sonucu, kalan sorun veya belirsizlik.
  Kodun tamamını özete koyma.

İŞ TARİFİ
"""
REVIEWER = """Sen kontrolcüsün. Aşağıdaki değişikliği incele, hiçbir dosyayı değiştirme.
Yalnızca gerçek hataları, eksik kalan istekleri ve riskleri önem sırasıyla yaz: dosya:satır,
sorun, önerilen düzeltme. Sorun yoksa yalnızca "Sorun yok" yaz. En çok 20 satır.

İSTENEN
"""


def run(harness, name, args, cancel):
    config = roles()
    if not config.get("enabled"):
        raise Problem("Roller kapalı. Bu işi kendin yapabilirsin.")
    folder = os.path.realpath(os.path.expanduser(str(args.get("klasor") or "")))
    if not args.get("klasor") or not os.path.isabs(os.path.expanduser(args["klasor"])) \
            or not os.path.isdir(folder):
        raise Problem("klasor, var olan bir klasörün tam yolu olmalı.")
    if (HOME + "/").startswith(folder.rstrip("/") + "/"):
        raise Problem("Ana klasörde veya üstünde çalışılamaz; proje klasörünü ver.")
    if excluded(config, folder):
        raise Problem("Bu klasör hariç tutulmuş. Bu işi kendin yapabilirsin.")
    task = str(args.get("gorev") or "").strip()
    if not task:
        raise Problem("gorev boş olamaz.")
    writes = name == "kodla"
    worker = role(config, harness, "coder" if writes else "reviewer")
    if not worker:
        raise Problem("Kodlayıcı atanmamış. Kullanıcıya AiUsage > Ekip ekranını hatırlat."
                      if writes else "Kontrolcü atanmamış; bu adımı atla.")
    thread = args.get("devam") or None
    if thread:
        tool, _, thread = str(thread).partition(":")
        if tool != worker["tool"] or not re.fullmatch(r"[0-9a-fA-F-]{16,64}", thread):
            raise Problem("devam kimliği bu kodlayıcıya ait değil; devam vermeden yeniden çağır.")
    prompt = (CODER if writes else REVIEWER) + task
    if not writes:
        diff = git(folder, "diff", "HEAD") or git(folder, "diff")
        status = git(folder, "status", "--short")
        if len(diff) > DIFF_LIMIT:
            diff = diff[:DIFF_LIMIT] + "\n[kısaltıldı; kalanını dosyalardan oku]"
        prompt += "\n\nGIT DURUMU (?? ile başlayan yeni dosyaları ayrıca oku)\n%s\n\nDIFF\n%s" % (
            status or "(git bilgisi yok, dosyaları oku)", diff or "(yok)")
    job = {"id": "%x-%x" % (time.time_ns(), os.getpid()), "role": "coder" if writes else "reviewer",
           "tool": worker["tool"], "model": worker["model"], "effort": worker.get("effort"),
           "folder": folder, "start": time.time(), "pid": os.getpid()}
    with exclusive(folder) if writes else contextlib.nullcontext():
        log(dict(job, state="running"))
        state, tokens = "failed", 0
        try:
            answer, thread, tokens, reason = execute(worker, folder, prompt, writes, thread, cancel)
            state = "cancelled" if cancel.is_set() else "failed" if reason else "done"
        finally:
            log(dict(job, state=state, end=time.time(), tokens=tokens))
        changed = git(folder, "status", "--short") if writes else ""
    label = "%s %s" % (worker["model"], worker.get("effort") or "")
    parts = ["[%s · %d sn · %d token]" % (label.strip(), time.time() - job["start"], tokens)]
    if reason:
        parts.append("HATA: " + reason)
    if answer:
        parts.append(answer.strip()[:8000])
    if changed:
        parts.append("Klasördeki tüm commitlenmemiş değişiklikler:\n" + changed[:3000])
    if writes and thread:
        parts.append("Düzeltme için devam: %s:%s" % (worker["tool"], thread))
    return "\n\n".join(parts), bool(reason)


def ask_local(args, cancel):
    """Runs one question on the local model. It is never started from here: it needs most of the RAM."""
    if not roles().get("local"):
        raise Problem("Yerel model kapatılmış. Bu işi kendin yap.")
    node = shutil.which("node", path="/opt/homebrew/bin:/usr/local/bin:" + (os.environ.get("PATH") or ""))
    if not node or not os.path.exists(LOCAL):
        raise Problem("Yerel model servisi kurulu değil.")
    with tempfile.TemporaryFile() as out, tempfile.TemporaryFile() as source:
        source.write(json.dumps({k: args.get(k) for k in ("gorev", "klasor", "dosyalar")}).encode())
        source.seek(0)
        process = subprocess.Popen([node, LOCAL, "sor"], stdin=source, stdout=out,
                                   stderr=subprocess.DEVNULL, start_new_session=True)
        end = time.time() + 15 * 60
        while process.poll() is None:
            if cancel.wait(0.2) or time.time() > end:
                stop(process)
                raise Problem("Yerel model işi durduruldu.")
        out.seek(0)
        try:
            data = json.loads(out.read())
        except ValueError:
            raise Problem("Yerel model yanıt vermedi.")
    if data.get("error"):
        raise Problem(data["error"])
    note = "\n\n[Cevap sınırında kesildi]" if data.get("truncated") else ""
    return data["text"] + note, False


# MARK: MCP

FOLDER = {"type": "string", "description": "Proje klasörünün tam yolu"}
TOOLS = [
    {
        "name": "kodla",
        "description": "Bir kodlama işini kullanıcının atadığı kodlayıcı modele verir. Model "
                       "klasördeki dosyaları değiştirir, test eder ve kısa özet döndürür. "
                       "Dakikalar sürebilir.",
        "inputSchema": {
            "type": "object",
            "properties": {
                "klasor": FOLDER,
                "gorev": {"type": "string", "description":
                          "Kendi başına yeterli iş tarifi: amaç, ilgili dosyalar, kararlar, kabul "
                          "ölçütü ve çalıştırılacak testler. Kodlayıcı sohbeti görmez."},
                "devam": {"type": "string", "description":
                          "Önceki sonuçtaki devam kimliği. Aynı işin düzeltmesinde ver; projeyi "
                          "yeniden okumayı önler."},
            },
            "required": ["klasor", "gorev"],
        },
        "annotations": {"title": "Kodlayıcıya ver", "readOnlyHint": False,
                        "destructiveHint": True, "openWorldHint": True},
    },
    {
        "name": "incele",
        "description": "Commitlenmemiş değişiklikleri kullanıcının atadığı kontrolcü modele "
                       "inceletir. Dosya değiştirmez.",
        "inputSchema": {
            "type": "object",
            "properties": {
                "klasor": FOLDER,
                "gorev": {"type": "string", "description": "Ne istenmişti ve neye dikkat edilmeli"},
            },
            "required": ["klasor", "gorev"],
        },
        "annotations": {"title": "Kontrolcüye ver", "readOnlyHint": True, "openWorldHint": True},
    },
]


LOCAL_TOOL = {
    "name": "yerel",
    "description": "Bu Mac'te çalışan küçük Qwen4 modeline basit bir metin işi verir: özet, çeviri, "
                   "taslak, listeleme, dosyadan bilgi çıkarma. Dosyaları kendisi okur, içerikleri "
                   "senin bağlamına girmez; kota harcamaz. Kod yazma, karar ve kesinlik gereken "
                   "işlerde kullanma, önemli bilgiyi doğrula. İstek ve dosyalar yaklaşık 5.000 "
                   "token'ı aşarsa böl.",
    "inputSchema": {
        "type": "object",
        "properties": {
            "gorev": {"type": "string", "description": "Kendi başına anlaşılır iş tarifi"},
            "klasor": dict(FOLDER, description="Dosya verilecekse proje klasörünün tam yolu"),
            "dosyalar": {"type": "array", "items": {"type": "string"},
                         "description": "Klasöre göre metin dosyası yolları"},
        },
        "required": ["gorev"],
    },
    "annotations": {"title": "Yerel modele sor", "readOnlyHint": True, "openWorldHint": False},
}


def tools():
    """Nothing is listed while switched off or inside a worker: no tokens, no recursion."""
    if os.environ.get(WORKER):
        return []
    config = roles()
    return (TOOLS if config.get("enabled") else []) + ([LOCAL_TOOL] if config.get("local") else [])


def serve(harness):
    lock = threading.Lock()
    active = {}

    def send(message):
        with lock:
            with contextlib.suppress(BrokenPipeError):
                sys.stdout.write(json.dumps(dict(message, jsonrpc="2.0"), ensure_ascii=False) + "\n")
                sys.stdout.flush()

    def call(key, params, cancel):
        done = threading.Event()
        token = (params.get("_meta") or {}).get("progressToken")

        def pulse():
            n = 0
            while not done.wait(15):
                n += 1
                send({"method": "notifications/progress", "params": {
                    "progressToken": token, "progress": n, "message": "%d sn" % (n * 15)}})

        if token is not None:
            threading.Thread(target=pulse, daemon=True).start()
        try:
            args = params.get("arguments") or {}
            text, failed = ask_local(args, cancel) if params["name"] == "yerel" \
                else run(harness, params["name"], args, cancel)
        except Problem as e:
            text, failed = str(e), True
        except Exception as e:
            text, failed = "Köprü hatası: %s: %s" % (type(e).__name__, e), True
        done.set()
        active.pop(key, None)
        if not cancel.is_set():
            send({"id": key, "result": {
                "content": [{"type": "text", "text": text}], "isError": failed}})

    def close(*_):
        raise SystemExit

    signal.signal(signal.SIGTERM, close)
    try:
        for line in sys.stdin:
            try:
                message = json.loads(line)
            except ValueError:
                continue
            if not isinstance(message, dict):
                continue
            key, method = message.get("id"), message.get("method")
            params = message.get("params") or {}
            if method == "notifications/cancelled":
                if params.get("requestId") in active:
                    active[params["requestId"]][0].set()
            elif key is None or method is None:
                continue
            elif method == "initialize":
                send({"id": key, "result": {
                    "protocolVersion": params.get("protocolVersion") or "2025-06-18",
                    "capabilities": {"tools": {}},
                    "serverInfo": {"name": "ekip", "version": "1.0"}}})
            elif method == "ping":
                send({"id": key, "result": {}})
            elif method == "tools/list":
                send({"id": key, "result": {"tools": tools()}})
            elif method == "tools/call" and params.get("name") in ("kodla", "incele", "yerel"):
                cancel = threading.Event()
                thread = threading.Thread(target=call, args=(key, params, cancel))
                active[key] = (cancel, thread)
                thread.start()
            else:
                send({"id": key, "error": {"code": -32601, "message": "Desteklenmiyor"}})
    finally:
        for cancel, thread in list(active.values()):
            cancel.set()
        for _, thread in list(active.values()):
            thread.join(12)


# MARK: Hooks


def guide(config, harness):
    def label(worker):
        return " ".join(filter(None, [worker["model"], worker.get("effort")]))

    reviewer = role(config, harness, "reviewer")
    text = """EKİP MODU (kullanıcı AiUsage > Ekip ekranından açtı). Bu sohbette sen beyinsin.
- Oku, araştır, tasarla, planla. Kod yazma veya değiştirme; bunu terminal komutuyla da yapma.
- Kod gerektiren her işi "ekip" MCP sunucusunun kodla aracına ver (kodlayıcı: {coder}). Araç
  listede görünmüyorsa araç aramasıyla bul. Kodlayıcı sohbeti görmez: gorev alanına amaç, dosya
  yolları, kararlar ve kabul ölçütünü yaz. Büyük işi sırayla verilecek parçalara böl.
- Dönen özeti ve gerekli testi kontrol et; dosyaların tamamını yeniden okuma. Düzeltme gerekirse
  aynı araca devam kimliğiyle ver, en çok 2 tur; sonra durumu kullanıcıya anlat.
{review}
- Soru, sohbet ve plan için kodlayıcı çağırma. Markdown notlarını kendin yazabilirsin.
- Kullanıcı mesajında "kendin yap" derse o mesajdaki işi doğrudan sen yaparsın.
- Araç hata verirse veya yoksa kodu kendin yazma; hatayı kullanıcıya söyle ve "kendin yap"
  diyebileceğini hatırlat."""
    return text.format(
        coder=label(role(config, harness, "coder")),
        review="- Riskli veya büyük değişiklikte sonra incele aracını çağır (kontrolcü: %s)."
               % label(reviewer) if reviewer else "- Kontrolcü atanmamış; incele aracını çağırma.")


def targets(tool, data):
    """Files an edit tool touches, or None when unknown."""
    if tool == "apply_patch":
        patch = data.get("command") or data.get("input") or data.get("patch") or ""
        if isinstance(patch, list):
            patch = "\n".join(map(str, patch))
        return re.findall(r"^\*\*\* (?:Add File|Update File|Delete File|Move to): (.+?)\s*$",
                          patch, re.M)
    path = data.get("file_path") or data.get("notebook_path")
    return [path] if path else []


def hook(harness):
    if os.environ.get(WORKER):
        return
    data = json.load(sys.stdin)
    event = data.get("hook_event_name")
    session = re.sub(r"[^\w-]", "", str(data.get("session_id") or ""))
    config = roles()
    if not session:
        return
    mark = SESSIONS + "/" + session
    on = config.get("enabled") and role(config, harness, "coder") \
        and not excluded(config, data.get("cwd") or "/")

    def reply(**fields):
        print(json.dumps({"hookSpecificOutput": dict(fields, hookEventName=event)},
                         ensure_ascii=False))

    if event == "SessionStart":
        if on:
            os.makedirs(SESSIONS, exist_ok=True)
            for name in os.listdir(SESSIONS):
                with contextlib.suppress(OSError):
                    if time.time() - os.path.getmtime(SESSIONS + "/" + name) > 30 * 86400:
                        os.unlink(SESSIONS + "/" + name)
            write(mark, "")
            reply(additionalContext=guide(config, harness))
        else:
            with contextlib.suppress(FileNotFoundError):
                os.unlink(mark)
        return
    # Chats opened before the switch have neither the guide nor the tools: leave them alone.
    if not on or not os.path.exists(mark):
        return
    if event == "UserPromptSubmit":
        own = re.search(r"\bkendin\s+yap", str(data.get("prompt") or ""), re.I)
        write(mark, "own" if own else "")
        if own:
            reply(additionalContext="Kullanıcı bu mesajdaki işi kendin yapmanı istedi; "
                                    "dosyaları doğrudan düzenleyebilirsin.")
    elif event == "PreToolUse":
        tool = data.get("tool_name") or ""
        reason = None
        if tool.startswith("mcp__ekip") and tool.endswith("kodla"):
            if data.get("permission_mode") == "plan":
                reason = "Plan modunda kodlama işi verilemez. Önce planı kullanıcıya onaylat."
        elif tool in EDIT_TOOLS:
            with open(mark, encoding="utf-8") as f:
                own = f.read() == "own"
            files = targets(tool, data.get("tool_input") or {})
            if not own and not (files and all(f.lower().endswith(".md") for f in files)):
                reason = ("Ekip modunda kodu kodlayıcı yazar. İşi ekip sunucusunun kodla aracına "
                          "ver. Kullanıcı \"kendin yap\" derse doğrudan düzenleyebilirsin.")
        if reason:
            reply(permissionDecision="deny", permissionDecisionReason=reason)


# MARK: Install

BEGIN, END = "# >>> AiUsage ekip", "# <<< AiUsage ekip"


def hook_command(harness):
    # Exit 0 when the script is gone, so a removed app never breaks a chat.
    return "test -f '%s' && exec %s '%s' hook %s; exit 0" % (INSTALLED, PYTHON, INSTALLED, harness)


def with_hooks(settings, harness, install):
    """Adds or removes only our own entries; the others keep their order and position."""
    hooks = settings.setdefault("hooks", {})
    matchers = {"SessionStart": None, "UserPromptSubmit": None,
                "PreToolUse": "Edit|Write|MultiEdit|NotebookEdit|apply_patch|mcp__ekip__kodla"}
    for event, matcher in matchers.items():
        entry = {"hooks": [{"type": "command", "command": hook_command(harness), "timeout": 10}]}
        if matcher:
            entry = dict(matcher=matcher, **entry)
        items = hooks.get(event, [])
        mine = [i for i, e in enumerate(items)
                if any(INSTALLED in (h.get("command") or "") for h in e.get("hooks", []))]
        if install and mine:
            items[mine[0]] = entry
        elif install:
            items.append(entry)
        else:
            items = [e for i, e in enumerate(items) if i not in mine]
        if items:
            hooks[event] = items
        else:
            hooks.pop(event, None)
    if not hooks:
        settings.pop("hooks")
    return settings


def without_block(text):
    return re.sub(r"\n*" + re.escape(BEGIN) + r".*?" + re.escape(END) + r"\n?", "\n", text,
                  flags=re.S)


def with_block(text):
    q = json.dumps
    block = "\n".join([
        BEGIN, "[mcp_servers.ekip]", "command = " + q(PYTHON),
        "args = [%s, \"serve\", \"codex\"]" % q(INSTALLED, ensure_ascii=False),
        "startup_timeout_sec = 20", "tool_timeout_sec = %d" % (TIMEOUT + 120), END])
    if BEGIN in text:
        return re.sub(re.escape(BEGIN) + r".*?" + re.escape(END), lambda _: block, text, flags=re.S)
    if re.search(r"^\s*\[mcp_servers\.ekip\]", text, re.M):
        raise Problem("Codex ayarında başka bir ekip sunucusu var.")
    return text.rstrip("\n") + "\n\n" + block + "\n"


def toml_get(text, key):
    head = re.split(r"^\s*\[", text, maxsplit=1, flags=re.M)[0]
    found = re.search(r'^%s\s*=\s*"([^"\n]*)"' % re.escape(key), head, re.M)
    return found.group(1) if found else None


def toml_set(text, key, value):
    """Sets or removes a top-level string key without touching anything else."""
    table = re.search(r"^\s*\[", text, re.M)
    cut = table.start() if table else len(text)
    head, tail = text[:cut], text[cut:]
    line = re.compile(r"^%s\s*=.*\n?" % re.escape(key), re.M)
    new = "" if value is None else "%s = %s\n" % (key, json.dumps(value))
    if line.search(head):
        head = line.sub(lambda _: new, head, count=1)
    else:
        head = new + head
    return head + tail


def change(path, edit):
    """Backs up once per change and only writes when the content differs."""
    try:
        with open(path, encoding="utf-8") as f:
            old = f.read()
    except FileNotFoundError:
        old = None
    new = edit(old or "")
    if new == (old or ""):
        return
    if old is not None:
        folder = DATA + "/backups"
        os.makedirs(folder, mode=0o700, exist_ok=True)
        base = os.path.basename(path).lstrip(".")
        copy = "%s/%s.%s" % (folder, time.strftime("%Y%m%d-%H%M%S"), base)
        shutil.copy2(path, copy)
        os.chmod(copy, 0o600)
        # The first copy is the state before AiUsage; keep it and the latest nine.
        for extra in sorted(glob.glob(folder + "/*." + glob.escape(base)))[1:-9]:
            os.unlink(extra)
    write(path, new)


def claude_brain(settings, wanted, state):
    """Sets the default model and effort for new chats; restores the old ones when released."""
    if wanted:
        if not state:
            state = {"model": settings.get("model"), "efforts": {}}
        model = wanted["model"]
        settings["model"] = model
        if wanted.get("effort"):
            entry = settings.setdefault("modelSettings", {}).setdefault(model, {})
            state["efforts"].setdefault(model, entry.get("effortLevel"))
            entry["effortLevel"] = wanted["effort"]
        state["set"] = model
        return state
    if state:
        if settings.get("model") == state.get("set"):
            if state["model"] is None:
                settings.pop("model")
            else:
                settings["model"] = state["model"]
        saved = settings.get("modelSettings", {})
        for model, effort in state["efforts"].items():
            if effort is None:
                saved.get(model, {}).pop("effortLevel", None)
                if not saved.get(model, True):
                    saved.pop(model)
            else:
                saved.setdefault(model, {})["effortLevel"] = effort
        if "modelSettings" in settings and not saved:
            settings.pop("modelSettings")
    return None


def codex_brain(text, wanted, state):
    keys = ("model", "model_reasoning_effort")
    if wanted:
        if not state:
            state = {"old": [toml_get(text, k) for k in keys]}
        values = (wanted["model"], wanted.get("effort") or state["old"][1])
        for key, value in zip(keys, values):
            text = toml_set(text, key, value)
        state["set"] = wanted["model"]
        return text, state
    if state:
        if toml_get(text, "model") == state.get("set"):
            for key, value in zip(keys, state["old"]):
                text = toml_set(text, key, value)
    return text, None


def register_claude(install):
    present = (load(CLAUDE_JSON, {}).get("mcpServers") or {}).get("ekip")
    wanted = [INSTALLED, "serve", "claude"]
    if install and present:
        if present.get("args") == wanted:
            return
        raise Problem("Claude ayarında başka bir ekip sunucusu var.")
    if not install and (not present or present.get("args") != wanted):
        return
    # Claude owns this busy file, so its own CLI makes the change.
    args = [binary("claude"), "mcp"]
    args += ["add", "-s", "user", "ekip", "--", PYTHON, *wanted] if install \
        else ["remove", "-s", "user", "ekip"]
    result = subprocess.run(args, stdin=subprocess.DEVNULL, stdout=subprocess.PIPE,
                            stderr=subprocess.STDOUT, timeout=15, cwd=HOME)
    if result.returncode:
        raise Problem("Claude bağlantısı kurulamadı: " + result.stdout.decode(errors="replace")[-300:])


def apply(remove=False):
    os.makedirs(DATA, exist_ok=True)
    with open(DATA + "/apply.lock", "w") as lock:
        fcntl.flock(lock, fcntl.LOCK_EX)
        config = roles()
        team = bool(config.get("enabled")) and not remove
        on = team or bool(config.get("local")) and not remove
        installed = os.path.exists(DATA + "/state.json")
        if not on and not installed:
            return
        state = load(DATA + "/state.json", {})
        if on and os.path.realpath(__file__) != os.path.realpath(INSTALLED):
            with open(__file__, encoding="utf-8") as f:
                write(INSTALLED, f.read())

        def wanted(harness):
            return role(config, harness, "brain") if team else None

        def claude_settings(text):
            before = json.loads(text) if text.strip() else {}
            settings = json.loads(text) if text.strip() else {}
            with_hooks(settings, "claude", not remove)
            state["claude"] = claude_brain(settings, wanted("claude"), state.get("claude"))
            return text if settings == before else dump(settings)

        def codex_hooks(text):
            before = json.loads(text) if text.strip() else {}
            settings = json.loads(text) if text.strip() else {}
            with_hooks(settings, "codex", not remove)
            return text if settings == before else dump(settings)

        def codex_config(text):
            text = without_block(text) if remove else with_block(text)
            text, state["codex"] = codex_brain(text, wanted("codex"), state.get("codex"))
            return text

        if os.path.isdir(CLAUDE_HOME):
            change(CLAUDE_HOME + "/settings.json", claude_settings)
            write(DATA + "/state.json", dump(state))
            register_claude(not remove)
        if os.path.isdir(CODEX_HOME):
            change(CODEX_HOME + "/config.toml", codex_config)
            write(DATA + "/state.json", dump(state))
            change(CODEX_HOME + "/hooks.json", codex_hooks)
        if remove:
            os.unlink(DATA + "/state.json")


def main(args):
    if args[:1] == ["serve"] and args[1:] in (["claude"], ["codex"]):
        serve(args[1])
    elif args[:1] == ["hook"] and args[1:] in (["claude"], ["codex"]):
        # A hook problem must never block the user's chat.
        with contextlib.suppress(Exception):
            hook(args[1])
    elif args in (["apply"], ["uninstall"]):
        try:
            apply(remove=args == ["uninstall"])
            print(json.dumps({"ok": True}))
        except (Problem, OSError, ValueError, subprocess.SubprocessError) as e:
            print(json.dumps({"error": str(e)}, ensure_ascii=False))
    else:
        sys.exit(__doc__)


if __name__ == "__main__":
    main(sys.argv[1:])
