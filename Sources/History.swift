import Foundation
import SQLite3

enum Period: String, CaseIterable {
  case day = "Günlük"
  case week = "Haftalık"
  case month = "Aylık"
  var current: String {
    switch self {
    case .day: return "Bugün"
    case .week: return "Bu hafta"
    case .month: return "Bu ay"
    }
  }
  var component: Calendar.Component {
    switch self {
    case .day: return .day
    case .week: return .weekOfYear
    case .month: return .month
    }
  }
}
struct Bin: Identifiable {
  let id: Date
  var delta: Double = 0
  var resets = 0
  var observed = false
}
final class History {
  private var db: OpaquePointer?
  init(path: String? = nil) throws {
    let dir = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
      .appendingPathComponent("AI Usage Monitor")
    if path == nil {
      try FileManager.default.createDirectory(
        at: dir, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
    }
    guard sqlite3_open(path ?? dir.appendingPathComponent("history.sqlite").path, &db) == SQLITE_OK
    else { throw Issue("Geçmiş açılamadı") }
    try run(
      """
      CREATE TABLE IF NOT EXISTS samples(k TEXT,t REAL,used REAL,deadline REAL,delta REAL,PRIMARY KEY(k,t));
      CREATE TABLE IF NOT EXISTS resets(k TEXT,t REAL,seen REAL,PRIMARY KEY(k,t));
      CREATE TABLE IF NOT EXISTS alerts(k TEXT,level INTEGER,t REAL,PRIMARY KEY(k,level));
      """)
  }
  deinit { sqlite3_close(db) }
  private func run(_ sql: String) throws {
    guard sqlite3_exec(db, sql, nil, nil, nil) == SQLITE_OK else {
      throw Issue("SQLite yazma hatası")
    }
  }
  @discardableResult private func query(_ sql: String, _ key: String, _ args: [Double] = []) throws
    -> [[Double]]
  {
    var stmt: OpaquePointer?
    guard sqlite3_prepare_v2(db, sql, -1, &stmt, nil) == SQLITE_OK else {
      throw Issue("Geçmiş okunamadı")
    }
    defer { sqlite3_finalize(stmt) }
    sqlite3_bind_text(stmt, 1, key, -1, unsafeBitCast(-1, to: sqlite3_destructor_type.self))
    for (i, x) in args.enumerated() { sqlite3_bind_double(stmt, Int32(i + 2), x) }
    var rows = [[Double]]()
    while true {
      switch sqlite3_step(stmt) {
      case SQLITE_ROW:
        rows.append((0..<sqlite3_column_count(stmt)).map { sqlite3_column_double(stmt, $0) })
      case SQLITE_DONE: return rows
      default: throw Issue("Geçmiş işlenemedi")
      }
    }
  }
  func record(_ q: inout Quota, now: Date) throws -> [Int] {
    let t = now.timeIntervalSince1970
    let k = q.id
    let end = q.reset?.timeIntervalSince1970 ?? 0
    try run("BEGIN IMMEDIATE")
    do {
      let last = try query(
        "SELECT t,used,deadline FROM samples WHERE k=? ORDER BY t DESC LIMIT 1", k
      ).first
      var reset = false
      var delta = 0.0
      if let last {
        reset = last[2] > 0 && last[2] <= t && (end > t || (end == 0 && q.used < last[1]))
        if reset {
          try query("INSERT OR IGNORE INTO resets VALUES(?,?,?)", k, [last[2], t])
          try query("DELETE FROM alerts WHERE k=?", k)
          delta = q.used
        } else {
          delta = max(0, q.used - last[1])
        }
      }
      // Store changes plus sparse baselines for the rolling consumption rate.
      if last == nil || last![1] != q.used || reset || t - last![0] >= 600
        || abs(end - last![2]) > 600
      {
        try query("INSERT INTO samples VALUES(?,?,?,?,?)", k, [t, q.used, end, delta])
      }
      var alerts = [Int]()
      for level in [80, 90, 100] where q.used >= Double(level) {
        try query("INSERT OR IGNORE INTO alerts VALUES(?,?,?)", k, [Double(level), t])
        if sqlite3_changes(db) > 0 { alerts.append(level) }
      }
      let baseline = try query(
        """
        SELECT t,used FROM samples WHERE k=?1 AND t>=?2 AND t>=COALESCE((SELECT MAX(seen) FROM resets WHERE k=?1),0)
        ORDER BY t LIMIT 1
        """, k, [t - 3600]
      ).first
      if let b = baseline, t - b[0] >= 300, q.used > b[1], q.used < 100 {
        let eta = t + (100 - q.used) * (t - b[0]) / (q.used - b[1])
        if end == 0 || eta < end { q.forecast = Date(timeIntervalSince1970: eta) }
      }
      try run("COMMIT")
      return alerts
    } catch {
      try? run("ROLLBACK")
      throw error
    }
  }
  func bins(_ key: String, period: Period, now: Date = Date()) throws -> [Bin] {
    var cal = Calendar.current
    cal.firstWeekday = 2
    let interval = cal.dateInterval(of: period.component, for: now)!
    let unit: Calendar.Component = period == .day ? .hour : .day
    var bins = [Bin]()
    var d = interval.start
    while d < interval.end {
      bins.append(Bin(id: d))
      d = cal.date(byAdding: unit, value: 1, to: d)!
    }
    let args = [interval.start.timeIntervalSince1970, interval.end.timeIntervalSince1970]
    for row in try query("SELECT t,delta FROM samples WHERE k=? AND t>=? AND t<?", key, args) {
      if let i = bins.lastIndex(where: { $0.id.timeIntervalSince1970 <= row[0] }) {
        bins[i].observed = true
        bins[i].delta += row[1]
      }
    }
    for row in try query("SELECT t FROM resets WHERE k=? AND t>=? AND t<?", key, args) {
      if let i = bins.lastIndex(where: { $0.id.timeIntervalSince1970 <= row[0] }) {
        bins[i].resets += 1
      }
    }
    return bins
  }
}
