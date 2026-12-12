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
    print("History checks passed")
  }
}
