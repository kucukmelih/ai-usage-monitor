import Foundation

struct Antigravity: Source {
  let service = Service.agy
  func read() async throws -> Reading {
    try Reading(rows: parse(object(CLI.run("agy", ["usage", "--json"]))))
  }
  func parse(_ json: JSON) -> [Quota] {
    guard let command = json["command"] as? JSON, let data = command["data"] as? JSON,
      let groups = data["groups"] as? [JSON]
    else { return [] }
    var rows = [Quota]()
    for group in groups {
      guard let name = group["name"] as? String, let buckets = group["buckets"] as? [JSON] else {
        continue
      }
      let detail = group["description"] as? String ?? ""
      let model =
        detail.hasPrefix("Models within this group: ")
        ? String(detail.dropFirst("Models within this group: ".count)) : name
      for bucket in buckets {
        guard let id = bucket["id"] as? String, let left = bucket["remaining_fraction"] as? Double,
          let window = bucket["window"] as? String
        else { continue }
        let label =
          ["weekly": "Haftalık", "monthly": "Aylık", "daily": "Günlük", "five_hour": "5 saat"][
            window] ?? window
        rows.append(
          Quota(
            service: service, key: name + "/" + id, model: model, window: label,
            used: (1 - left) * 100, reset: timestamp(bucket["reset_time"])))
      }
    }
    return rows
  }
}
