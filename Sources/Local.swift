import Foundation

/// Mirrors the output of LocalLLM/servis/qwen4.mjs.
struct LocalSettings: Codable, Equatable {
  var ctx: Int
  var maxOutput: Int
  var effort: String
  var budget: Int
  var temperature: Double?
  var mtp: Bool
  /// Minutes without a request before the model is unloaded; 0 keeps it loaded.
  var idle: Int
}
struct LocalStatus: Decodable, Equatable {
  enum State: String, Decodable { case off, loading, ready, other }
  struct Count: Decodable, Equatable {
    let input: Int
    let output: Int
    enum CodingKeys: String, CodingKey { case input = "in", output = "out" }
  }
  struct Usage: Decodable, Equatable {
    let today: Count
    let total: Count
  }
  let state: State
  let error: String?
  let settings: LocalSettings
  /// The settings the running model was started with.
  let active: LocalSettings?
  let speed: Int?
  let usage: Usage
}
@MainActor final class LocalStore: ObservableObject {
  /// Nil when the LocalLLM service is not installed.
  @Published private(set) var status: LocalStatus?
  @Published private(set) var problem: String?
  /// Commands from the buttons and menus that have not finished yet.
  @Published private var pending = 0
  var working: Bool { pending > 0 }
  nonisolated static let script =
    ProcessInfo.processInfo.environment["QWEN4_SCRIPT"] ?? CLI.home + "/.localllm/qwen4/qwen4.mjs"
  private var chain: Task<Void, Never>?
  private var loop: Task<Void, Never>?

  /// Checks often only while the panel is open.
  func start(visible: @escaping @MainActor () -> Bool) {
    loop = Task { [weak self] in
      var ticks = 0
      while !Task.isCancelled {
        if ticks % 20 == 0 || visible() { await self?.refresh().value }
        ticks += 1
        try? await Task.sleep(for: .seconds(3))
      }
    }
  }
  @discardableResult func refresh() -> Task<Void, Never> { send(["durum"], action: false) }
  func launch() { send(["baslat"]) }
  func stop() { send(["durdur"]) }
  func restart() {
    send(["durdur"])
    send(["baslat"])
  }
  func update(_ edit: (inout LocalSettings) -> Void) {
    guard var new = status?.settings else { return }
    edit(&new)
    // A nil temperature must be sent as null, which means automatic.
    guard new != status?.settings, let data = try? JSONEncoder().encode(new),
      var json = try? object(data)
    else { return }
    if new.temperature == nil { json["temperature"] = NSNull() }
    guard let body = try? JSONSerialization.data(withJSONObject: json) else { return }
    send(["ayar", String(decoding: body, as: UTF8.self)])
  }
  /// Commands run one after another, so a late status never overwrites a newer one.
  @discardableResult private func send(_ args: [String], action: Bool = true) -> Task<Void, Never> {
    let previous = chain
    if action { pending += 1 }
    let task = Task {
      await previous?.value
      defer { if action { pending -= 1 } }
      guard FileManager.default.fileExists(atPath: Self.script) else {
        status = nil
        return
      }
      let result = await Task.detached { () -> (LocalStatus?, String?) in
        do {
          let data = try CLI.run("node", [Self.script] + args)
          if let status = try? JSONDecoder().decode(LocalStatus.self, from: data) {
            return (status, nil)
          }
          return (nil, try object(data)["error"] as? String ?? "Yanıt okunamadı")
        } catch { return (nil, (error as? Issue)?.message ?? "Servis çalışmadı") }
      }.value
      if let new = result.0, new != status { status = new }
      if action { problem = result.1 }
    }
    chain = task
    return task
  }
}
