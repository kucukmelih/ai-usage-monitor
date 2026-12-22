import Foundation

/// The tools that can take a role. Raw values are shared with Bridge/ekip.py.
enum Tool: String, Codable, CaseIterable {
  case claude, codex
  var service: Service { self == .claude ? .claude : .codex }
  var name: String { self == .claude ? "Claude" : "Codex" }
}
struct Role: Codable, Equatable {
  var tool: Tool
  var model: String
  var effort: String?
}
struct Team: Codable, Equatable {
  var brain: Role?
  var coder: Role?
  var reviewer: Role?
}
struct RolesConfig: Codable, Equatable {
  var enabled = false
  var claude = Team()
  var codex = Team()
  var excluded = [String]()
  /// Lets Claude and Codex ask the local model. Optional, so older files still load.
  var local: Bool?
  subscript(tool: Tool) -> Team {
    get { tool == .claude ? claude : codex }
    set { if tool == .claude { claude = newValue } else { codex = newValue } }
  }
}
struct ModelOption: Identifiable {
  let tool: Tool
  let id: String
  let name: String
  let efforts: [String]
  var preferred: String?

  static let claude: [ModelOption] = [
    ("claude-fable-5-2", "Fable 5.2"), ("claude-opus-5-6", "Opus 5.6"),
    ("claude-sonnet-5-6", "Sonnet 5.6"), ("claude-haiku-5-5", "Haiku 5.5"),
  ].map {
    ModelOption(
      tool: .claude, id: $0.0, name: $0.1, efforts: ["low", "medium", "high", "xhigh", "max"],
      preferred: "medium")
  }
  /// Codex keeps the account's current model list, with the effort levels of each model.
  static func codex(_ data: Data) -> [ModelOption] {
    guard let models = (try? object(data))?["models"] as? [JSON] else { return [] }
    return models.compactMap { m in
      guard m["visibility"] as? String == "list", let id = m["slug"] as? String else { return nil }
      return ModelOption(
        tool: .codex, id: id, name: m["display_name"] as? String ?? id,
        efforts: (m["supported_reasoning_levels"] as? [JSON] ?? []).compactMap {
          $0["effort"] as? String
        }, preferred: m["default_reasoning_level"] as? String)
    }
  }
}
struct Job: Codable, Identifiable {
  let id: String
  let role: String
  let model: String
  let folder: String
  let start: Double
  let pid: Int32
  let state: String
  var end: Double?
  var tokens: Int?
  /// The newest entry per job; a "running" one whose bridge is gone was cut off.
  static func recent(_ data: Data, count: Int = 3) -> [Job] {
    var seen = Set<String>()
    var jobs = [Job]()
    for line in data.split(separator: 10).reversed() {
      guard let job = try? JSONDecoder().decode(Job.self, from: Data(line)),
        seen.insert(job.id).inserted
      else { continue }
      if job.state == "running" && kill(job.pid, 0) != 0 { continue }
      jobs.append(job)
      if jobs.count == count { break }
    }
    return jobs
  }
}
@MainActor final class RolesStore: ObservableObject {
  enum Reminder {
    case nextJob, newChat
    var text: String {
      self == .nextJob
        ? "Kaydedildi. Bir sonraki işte geçerli." : "Kaydedildi. Yeni sohbet açınca geçerli."
    }
  }
  @Published private(set) var config = RolesConfig()
  @Published private(set) var reminder: Reminder?
  @Published private(set) var problem: String?
  @Published private(set) var codexModels = [ModelOption]()
  private var pending: Task<Void, Never>?
  private var fade: Task<Void, Never>?
  /// EKIP_DATA moves the shared files elsewhere for tests, as in Bridge/ekip.py.
  static let folder = URL(
    fileURLWithPath: ProcessInfo.processInfo.environment["EKIP_DATA"]
      ?? CLI.home + "/Library/Application Support/AI Usage Monitor")
  private var file: URL { Self.folder.appendingPathComponent("roles.json") }

  init() {
    if let data = try? Data(contentsOf: file) {
      if let saved = try? JSONDecoder().decode(RolesConfig.self, from: data) {
        config = saved
      } else {
        problem = "Rol ayarları okunamadı; yeniden seçin"
      }
    }
    loadModels()
    // Refreshes the installed bridge after an app update.
    if config.enabled || config.local == true { apply() }
  }
  func loadModels() {
    let cache = URL(fileURLWithPath: CLI.home + "/.codex/models_cache.json")
    codexModels = (try? Data(contentsOf: cache)).map(ModelOption.codex) ?? []
  }
  func options(_ tool: Tool) -> [ModelOption] { tool == .claude ? ModelOption.claude : codexModels }
  func option(_ role: Role) -> ModelOption? { options(role.tool).first { $0.id == role.model } }

  func update(_ kind: Reminder, _ edit: (inout RolesConfig) -> Void) {
    var new = config
    edit(&new)
    guard new != config else { return }
    do {
      try FileManager.default.createDirectory(at: Self.folder, withIntermediateDirectories: true)
      let encoder = JSONEncoder()
      encoder.outputFormatting = [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes]
      try encoder.encode(new).write(to: file, options: .atomic)
    } catch {
      problem = "Rol ayarları kaydedilemedi"
      return
    }
    config = new
    problem = nil
    if new.enabled || kind == .newChat { remind(kind) }
    if kind == .newChat { apply() }
  }
  private func remind(_ kind: Reminder) {
    // A new chat also covers the next job, so the stronger reminder stays.
    if reminder != .newChat || kind == .newChat { reminder = kind }
    fade?.cancel()
    fade = Task {
      try? await Task.sleep(for: .seconds(10))
      if !Task.isCancelled { reminder = nil }
    }
  }
  /// Connects Claude and Codex to the bridge and writes the default brain model.
  private func apply() {
    guard let script = Bundle.main.path(forResource: "ekip", ofType: "py") else {
      problem = "Köprü dosyası bulunamadı"
      return
    }
    let previous = pending
    pending = Task {
      await previous?.value
      let result = await Task.detached { () -> String? in
        do {
          return try object(CLI.run("python3", [script, "apply"]))["error"] as? String
        } catch { return "Köprü kurulamadı" }
      }.value
      problem = result
      if result != nil { reminder = nil }
    }
  }
}
