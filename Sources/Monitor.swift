import AppKit
import SwiftUI
import UserNotifications

struct Snapshot {
  var rows: [Quota] = []
  var resets: SavedResets?
  var date: Date?
  var error: String?
  var retry: Date?
  /// A rate limit is only worth a warning once the values shown are no longer recent.
  var warning: String? {
    guard let retry else { return error }
    if let date, !rows.isEmpty, Date().timeIntervalSince(date) < 1800 { return nil }
    return "Sorgu sınırı · " + retry.formatted(date: .omitted, time: .shortened)
      + " sonrası denenecek"
  }
}
@MainActor final class Monitor: ObservableObject {
  @Published var states = [Service: Snapshot]()
  @Published var busy = false
  @Published var pinned = UserDefaults.standard.bool(forKey: "pinned")
  @Published var problem: String?
  /// Antigravity is off by default: not shown, queried, recorded or notified.
  @Published var showsAntigravity = UserDefaults.standard.bool(forKey: "showsAntigravity") {
    didSet {
      UserDefaults.standard.set(showsAntigravity, forKey: "showsAntigravity")
      if showsAntigravity { refresh() }
    }
  }
  var services: [Service] { Service.allCases.filter { $0 != .agy || showsAntigravity } }
  let history: History?
  var timer: Timer?
  private var asked = [Service: Date]()
  private var limits = [Service: Int]()
  var rows: [Quota] { services.flatMap { states[$0]?.rows ?? [] } }
  init() {
    history = try? History()
    if history == nil { problem = "Geçmiş açılamadı" }
  }
  func start() {
    let timer = Timer.scheduledTimer(withTimeInterval: 120, repeats: true) { [weak self] _ in
      Task { @MainActor in self?.refresh() }
    }
    timer.tolerance = 4
    self.timer = timer
    refresh()
  }
  /// Claude's endpoint rate limits frequent polling, so it is queried less often than the CLIs.
  private func due(_ service: Service, manual: Bool) -> Bool {
    if let retry = states[service]?.retry, retry > Date() { return false }
    guard service == .claude, !manual, let last = asked[service] else { return true }
    return Date().timeIntervalSince(last) >= 290
  }
  func refresh(manual: Bool = false) {
    guard !busy else { return }
    let all: [any Source] = [Claude(), Antigravity(), Codex()]
    let sources = all.filter {
      services.contains($0.service) && due($0.service, manual: manual)
    }
    guard !sources.isEmpty else { return }
    for source in sources { asked[source.service] = Date() }
    busy = true
    Task {
      await withTaskGroup(of: (Service, Result<Reading, Error>).self) { group in
        for source in sources {
          group.addTask {
            do {
              var reading = try await source.read()
              reading.rows = reading.rows.filter {
                $0.used.isFinite && $0.used >= 0 && $0.used <= 100
              }
              guard !reading.rows.isEmpty else { throw Issue("Kota bilgisi paylaşılmadı") }
              return (source.service, .success(reading))
            } catch {
              return (source.service, .failure(error))
            }
          }
        }
        for await (service, result) in group {
          var rows: [Quota]
          let resets: SavedResets?
          switch result {
          case .success(let values):
            rows = values.rows
            resets = values.resets
            limits[service] = 0
          case .failure(let error):
            var state = states[service] ?? Snapshot()
            if let limit = error as? RateLimit {
              limits[service, default: 0] += 1
              state.retry = Date().addingTimeInterval(
                backoff(limits[service]!, retryAfter: limit.retryAfter))
              state.error = nil
            } else {
              state.retry = nil
              state.error = (error as? Issue)?.message ?? "Bağlantı kurulamadı"
            }
            states[service] = state
            continue
          }
          let now = Date()
          for i in rows.indices {
            do {
              if let level = try history?.record(&rows[i], now: now).last {
                notify(rows[i], level)
              }
            } catch { problem = error.localizedDescription }
          }
          states[service] = Snapshot(rows: rows, resets: resets, date: now)
        }
      }
      busy = false
    }
  }
  func notify(_ q: Quota, _ level: Int) {
    let c = UNMutableNotificationContent()
    c.title = q.service.rawValue + " · " + q.title
    c.body = "Kullanım %\(level) eşiğine ulaştı."
    c.sound = .default
    let request = UNNotificationRequest(identifier: q.id + String(level), content: c, trigger: nil)
    UNUserNotificationCenter.current().add(request) { _ in }
  }
}
