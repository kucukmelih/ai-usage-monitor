import Foundation

struct Codex: Source {
  let service = Service.codex
  func read() async throws -> Reading {
    let rpc = """
      {"id":1,"method":"initialize","params":{"clientInfo":{"name":"ai_usage","version":"1.0"}}}
      {"method":"initialized","params":{}}
      {"id":2,"method":"account/rateLimits/read","params":{}}
      """
    let response = try object(CLI.run("codex", ["app-server"], rpc: rpc))
    guard let result = response["result"] as? JSON else {
      throw Issue("Codex oturumunu kontrol edin")
    }
    let plan = (result["rateLimits"] as? JSON)?["planType"] as? String
    return Reading(
      rows: parse(result), resets: SavedResets(result["rateLimitResetCredits"], plan: plan))
  }
  func parse(_ json: JSON) -> [Quota] {
    var limits = json["rateLimitsByLimitId"] as? [String: JSON] ?? [:]
    if let base = json["rateLimits"] as? JSON {
      limits[base["limitId"] as? String ?? "codex"] = base
    }
    var rows = [Quota]()
    for id in limits.keys.sorted() {
      guard let limit = limits[id] else { continue }
      let model = limit["limitName"] as? String ?? (id == "codex" ? "" : id)
      for key in ["primary", "secondary"] {
        guard let row = limit[key] as? JSON, let used = row["usedPercent"] as? Double else {
          continue
        }
        let minutes = row["windowDurationMins"] as? Int
        let title =
          minutes.map {
            [300: "5 saat", 10080: "Haftalık", 43200: "30 gün", 1440: "Günlük"][$0] ?? "\($0) dk"
          } ?? (key == "primary" ? "Birincil" : "İkincil")
        rows.append(
          Quota(
            service: service, key: id + "/" + key + "/" + title, model: model, window: title,
            used: used, reset: (row["resetsAt"] as? Double).map(Date.init(timeIntervalSince1970:))))
      }
    }
    return rows
  }
}
