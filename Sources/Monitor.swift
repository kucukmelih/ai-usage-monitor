import AppKit
import SwiftUI
import UserNotifications

struct Snapshot {
  var rows: [Quota] = []
  var date: Date?
  var error: String?
}
@MainActor final class Monitor: ObservableObject {
  @Published var states = [Service: Snapshot]()
  @Published var busy = false
  @Published var pinned = UserDefaults.standard.bool(forKey: "pinned")
  @Published var problem: String?
  @Published var selected: String?
  let history: History?
  var timer: Timer?
  var rows: [Quota] { Service.allCases.flatMap { states[$0]?.rows ?? [] } }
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
  func refresh() {
    guard !busy else { return }
    busy = true
    Task {
      await withTaskGroup(of: (Service, [Quota], String?).self) { group in
        for source: any Source in [Claude(), Antigravity(), Codex()] {
          group.addTask {
            do {
              let rows = try await source.read().filter {
                $0.used.isFinite && $0.used >= 0 && $0.used <= 100
              }
              guard !rows.isEmpty else { throw Issue("Kota bilgisi paylaşılmadı") }
              return (source.service, rows, nil)
            } catch {
              return (source.service, [], (error as? Issue)?.message ?? "Bağlantı kurulamadı")
            }
          }
        }
        for await (service, values, error) in group {
          if let error {
            states[service, default: Snapshot()].error = error
            continue
          }
          var rows = values
          let now = Date()
          for i in rows.indices {
            do {
              if let level = try history?.record(&rows[i], now: now).last {
                notify(rows[i], level)
              }
            } catch { problem = error.localizedDescription }
          }
          states[service] = Snapshot(rows: rows, date: now)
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
