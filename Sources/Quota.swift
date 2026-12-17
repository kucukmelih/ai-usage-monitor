import Foundation

typealias JSON = [String: Any]
enum Service: String, CaseIterable, Identifiable {
  case claude = "Claude Code"
  case agy = "Google Antigravity"
  case codex = "OpenAI Codex"
  var id: String { rawValue }
}
struct Quota: Identifiable {
  let service: Service
  let key: String
  let model: String
  let window: String
  let used: Double
  let reset: Date?
  var id: String { service.rawValue + "/" + key }
  var title: String { model.isEmpty ? window : model + " · " + window }
  var isShort: Bool { window == "5 saat" || window == "Günlük" }
  var forecast: Date?
}
struct Issue: LocalizedError {
  let message: String
  init(_ message: String) { self.message = message }
  var errorDescription: String? { message }
}
struct RateLimit: Error { let retryAfter: TimeInterval? }
/// Wait before the next query after `failures` consecutive 429 responses: 10, 20, 40, then 60 minutes.
func backoff(_ failures: Int, retryAfter: TimeInterval?) -> TimeInterval {
  let own = min(3600, 600 * pow(2, Double(max(1, failures) - 1)))
  return min(6 * 3600, max(own, retryAfter ?? 0))
}
extension [Quota] {
  /// The weekly limit that a shorter window of the same model draws from.
  func weekly(for q: Quota) -> Quota? {
    first { $0.service == q.service && $0.model == q.model && $0.window == "Haftalık" }
  }
  /// Rows with their own history: shorter windows are covered by their weekly limit.
  var charted: [Quota] { filter { q in weekly(for: q).map { $0.id == q.id || !q.isShort } ?? true } }
}
/// Saved rate limit resets that the user can redeem at any time.
struct SavedResets {
  let count: Int
  let expiry: Date?
  /// Limits a reset restores on this plan, per https://help.openai.com/en/articles/20001498
  let scope: String?
  /// Nil when the service reports none, or does not report them at all.
  init?(_ json: Any?, plan: String? = nil) {
    guard let json = json as? JSON, let count = json["availableCount"] as? Int, count > 0 else {
      return nil
    }
    self.count = count
    switch plan {
    case "plus": scope = "haftalık + 5 saat"
    case "pro", "prolite", "promax": scope = "haftalık"
    case "go": scope = "aylık"
    default: scope = nil
    }
    expiry = (json["credits"] as? [JSON] ?? [])
      .filter { $0["status"] as? String == "available" }
      .compactMap { $0["expiresAt"] as? Double }.min().map(Date.init(timeIntervalSince1970:))
  }
}
struct Reading {
  var rows: [Quota]
  var resets: SavedResets?
}
protocol Source {
  var service: Service { get }
  func read() async throws -> Reading
}
func timestamp(_ value: Any?) -> Date? {
  guard let s = value as? String else { return nil }
  let f = ISO8601DateFormatter()
  if let d = f.date(from: s) { return d }
  f.formatOptions.insert(.withFractionalSeconds)
  return f.date(from: s)
}
func object(_ data: Data) throws -> JSON {
  guard let json = try? JSONSerialization.jsonObject(with: data) as? JSON else {
    throw Issue("Yanıt okunamadı")
  }
  return json
}
enum CLI {
  static let home = FileManager.default.homeDirectoryForCurrentUser.path
  static let paths = [
    home + "/.gemini/bin", home + "/.local/bin", "/opt/homebrew/bin", "/usr/local/bin", "/usr/bin",
    "/bin",
  ]
  static func run(_ name: String, _ args: [String], rpc: String? = nil) throws -> Data {
    guard
      let path = (name == "security" ? ["/usr/bin"] : paths).map({ $0 + "/" + name }).first(
        where: FileManager.default.isExecutableFile)
    else { throw Issue(name + " bulunamadı") }
    let p = Process()
    let out = Pipe()
    let input = Pipe()
    p.executableURL = URL(fileURLWithPath: path)
    p.arguments = args
    p.environment = ProcessInfo.processInfo.environment.merging([
      "PATH": paths.joined(separator: ":")
    ]) { _, new in new }
    p.currentDirectoryURL = URL(fileURLWithPath: home)
    p.standardError = FileHandle.nullDevice
    p.standardOutput = out
    p.standardInput = input
    do { try p.run() } catch { throw Issue(name + " başlatılamadı") }
    let timeout = DispatchWorkItem { if p.isRunning { p.terminate() } }
    DispatchQueue.global().asyncAfter(deadline: .now() + 18, execute: timeout)
    defer {
      timeout.cancel()
      try? input.fileHandleForWriting.close()
      if p.isRunning { p.terminate() }
    }
    let reader = out.fileHandleForReading
    guard let rpc else {
      try input.fileHandleForWriting.close()
      let data = reader.readDataToEndOfFile()
      p.waitUntilExit()
      guard p.terminationStatus == 0 else { throw Issue("Oturumu kontrol edin") }
      return data
    }
    try input.fileHandleForWriting.write(contentsOf: Data((rpc + "\n").utf8))
    var buffer = Data()
    while buffer.count < 2_000_000 {
      let chunk = reader.availableData
      if chunk.isEmpty { break }
      buffer.append(chunk)
      while let end = buffer.firstIndex(of: 10) {
        let line = Data(buffer[..<end])
        buffer.removeSubrange(...end)
        if (try? object(line)["id"] as? Int) == 2 { return line }
      }
    }
    throw Issue("Codex yanıt vermedi")
  }
}
