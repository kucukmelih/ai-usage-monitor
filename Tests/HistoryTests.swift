import Foundation

@main struct Checks {
  static func main() throws {
    let db = try History(path: ":memory:")
    let start = Calendar.current.startOfDay(for: Date()).addingTimeInterval(36000)
    func record(_ t: Double, _ used: Double, _ end: Double = 3600) throws -> (Quota, [Int]) {
      var row = Quota(
        service: .codex, key: "test", model: "", window: "", used: used,
        reset: start.addingTimeInterval(end))
      let levels = try db.record(&row, now: start.addingTimeInterval(t))
      return (row, levels)
    }
    let first = try record(0, 75)
    precondition(first.0.forecast == nil && first.1.isEmpty)
    let next = try record(600, 80)
    precondition(next.1 == [80] && next.0.forecast == start.addingTimeInterval(3000))
    let same = try record(720, 80)
    precondition(same.1.isEmpty)
    let full = try record(840, 100)
    precondition(full.1 == [90, 100])
    let fresh = try record(3610, 2, 7200)
    precondition(fresh.0.forecast == nil)
    for period in Period.allCases {
      let bins = try db.bins(fresh.0.id, period: period, now: start)
      precondition(bins.reduce(0) { $0 + $1.delta } == 27)
      precondition(bins.reduce(0) { $0 + $1.resets } == 1)
    }
    let again = try record(3900, 81, 7500)
    precondition(again.1 == [80])
    let bins = try db.bins(again.0.id, period: .day, now: start)
    precondition(bins.reduce(0) { $0 + $1.resets } == 1)
    precondition(backoff(1, retryAfter: nil) == 600 && backoff(2, retryAfter: 0) == 1200)
    precondition(backoff(9, retryAfter: nil) == 3600 && backoff(1, retryAfter: 5000) == 5000)
    func quota(_ key: String, _ window: String, _ model: String = "") -> Quota {
      Quota(service: .claude, key: key, model: model, window: window, used: 1, reset: nil)
    }
    let rows = [
      quota("h", "5 saat"), quota("w", "Haftalık"), quota("wo", "Haftalık", "Opus"),
      quota("m", "Aylık"), quota("x", "5 saat", "Solo"),
    ]
    precondition(rows.weekly(for: rows[0])?.key == "w" && rows.weekly(for: rows[4]) == nil)
    precondition(rows.charted.map(\.key) == ["w", "wo", "m", "x"])
    precondition(SavedResets(nil) == nil && SavedResets(["availableCount": 0]) == nil)
    precondition(SavedResets(["availableCount": 1, "credits": NSNull()])?.count == 1)
    precondition(SavedResets(["availableCount": 1], plan: "plus")?.scope == "haftalık + 5 saat")
    precondition(SavedResets(["availableCount": 1], plan: "other")?.scope == nil)
    let saved = try SavedResets(
      object(
        Data(
          """
          {"availableCount":2,"credits":[{"status":"redeemed","expiresAt":50},
          {"status":"available","expiresAt":300},{"status":"available","expiresAt":200}]}
          """.utf8)))
    precondition(saved?.count == 2 && saved?.expiry == Date(timeIntervalSince1970: 200))
    print("History checks passed")
  }
}
