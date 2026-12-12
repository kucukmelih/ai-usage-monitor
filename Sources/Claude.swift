import Foundation

struct Claude: Source {
  let service = Service.claude
  func read() async throws -> [Quota] {
    let data = try CLI.run(
      "security", ["find-generic-password", "-s", "Claude Code-credentials", "-w"])
    guard let auth = try object(data)["claudeAiOauth"] as? JSON,
      let token = auth["accessToken"] as? String
    else { throw Issue("Claude Code oturumu gerekli") }
    var req = URLRequest(
      url: URL(string: "https://api.anthropic.com/api/oauth/usage")!, timeoutInterval: 15)
    req.setValue("Bearer " + token, forHTTPHeaderField: "Authorization")
    req.setValue("oauth-2025-04-20", forHTTPHeaderField: "anthropic-beta")
    let session = URLSession(configuration: .ephemeral)
    defer { session.invalidateAndCancel() }
    let (body, response) = try await session.data(for: req)
    let code = (response as? HTTPURLResponse)?.statusCode
    guard code == 200 else {
      if code == 429 { throw Issue("Sorgu sınırına ulaşıldı") }
      throw Issue("Claude Code oturumunu yenileyin (\(code ?? 0))")
    }
    return try parse(object(body))
  }
  func parse(_ json: JSON) -> [Quota] {
    let periods = [
      ("five_hour", "5 saat"), ("seven_day", "Haftalık"), ("one_month", "Aylık"),
      ("monthly", "Aylık"), ("thirty_day", "30 gün"), ("extra_usage", "Ek kullanım"),
    ]
    return periods.flatMap { prefix, label in
      json.keys.sorted().compactMap { key -> Quota? in
        guard key == prefix || key.hasPrefix(prefix + "_"), let row = json[key] as? JSON,
          row["is_enabled"] as? Bool != false, let used = row["utilization"] as? Double
        else { return nil }
        let model = key.dropFirst(prefix.count).split(separator: "_").joined(separator: " ")
          .capitalized
        return Quota(
          service: service, key: key, model: model, window: label, used: used,
          reset: timestamp(row["resets_at"]))
      }
    }
  }
}
