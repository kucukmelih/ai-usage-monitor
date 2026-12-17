import ServiceManagement
import SwiftUI

extension Service {
  var tint: Color {
    switch self {
    case .claude: return Color(red: 0.88, green: 0.42, blue: 0.26)
    case .agy: return Color(red: 0.34, green: 0.52, blue: 0.98)
    case .codex: return Color(red: 0.07, green: 0.68, blue: 0.54)
    }
  }
  var symbol: String {
    switch self {
    case .claude: return "sun.max.fill"
    case .agy: return "mountain.2.fill"
    case .codex: return "terminal.fill"
    }
  }
}
func number(_ x: Double) -> String { x.formatted(.number.precision(.fractionLength(0...2))) }
func percent(_ x: Double) -> String { "%" + number(x) }
func stamp(_ date: Date) -> String {
  date.formatted(
    .dateTime.day().month(.abbreviated).hour().minute().locale(Locale(identifier: "tr_TR")))
}
struct Countdown: View {
  let end: Date
  func remaining(_ now: Date) -> String {
    let n = Int(ceil(end.timeIntervalSince(now)))
    guard n > 0 else { return "Güncelleme bekleniyor" }
    return (n >= 86400 ? "\(n/86400)g " : "")
      + String(format: "%02d:%02d:%02d", n / 3600 % 24, n / 60 % 60, n % 60)
  }
  var body: some View {
    TimelineView(.periodic(from: .now, by: 1)) { context in
      Text(remaining(context.date)).monospacedDigit()
    }
  }
}
struct Meter: View {
  let q: Quota
  let stale: Bool
  @State private var hover = false
  var tint: Color { q.used >= 90 ? .red : q.used >= 80 ? .orange : q.service.tint }
  var body: some View {
    VStack(alignment: .leading, spacing: 6) {
      HStack(spacing: 5) {
        Text(q.title).fontWeight(.medium).lineLimit(2).help(q.title)
        Spacer(minLength: 1)
        HStack(spacing: 4) {
          Text("%" + number(q.used)).fontWeight(.semibold)
          Text("· %" + number(100 - q.used) + " kaldı").foregroundStyle(.secondary)
        }.monospacedDigit().fixedSize()
      }
      GeometryReader { g in
        Capsule().fill(.primary.opacity(0.085))
          .overlay(alignment: .leading) {
            Capsule().fill(
              LinearGradient(
                colors: [tint.opacity(0.72), tint], startPoint: .leading, endPoint: .trailing)
            )
            .frame(width: g.size.width * q.used / 100)
            .animation(.smooth(duration: 0.4), value: q.used)
          }
      }.frame(height: 6)
      if let end = q.reset {
        HStack(spacing: 4) {
          Image(systemName: "arrow.clockwise")
          Text(stamp(end))
          Spacer()
          if !stale { Countdown(end: end) }
        }.foregroundStyle(.secondary).font(.system(size: 11))
      }
      if !stale, let eta = q.forecast, eta > Date() {
        Label("Tahmini tükenme · " + stamp(eta), systemImage: "chart.line.uptrend.xyaxis")
          .font(.system(size: 11)).foregroundStyle(.secondary)
      }
    }.font(.system(size: 12)).padding(6)
      .background(.primary.opacity(hover ? 0.055 : 0), in: RoundedRectangle(cornerRadius: 9))
      .contentShape(Rectangle()).onHover { hover = $0 }.animation(
        .easeOut(duration: 0.14), value: hover)
  }
}
struct Card: View {
  let service: Service
  let state: Snapshot
  let select: (String) -> Void
  var body: some View {
    VStack(alignment: .leading, spacing: 3) {
      HStack(spacing: 7) {
        Image(systemName: service.symbol).font(.system(size: 13, weight: .semibold))
          .foregroundStyle(service.tint)
          .frame(width: 23, height: 23).background(
            service.tint.opacity(0.13), in: RoundedRectangle(cornerRadius: 7))
        Text(service.rawValue).font(.system(size: 13, weight: .semibold))
        Spacer()
        if let date = state.date {
          Text(date, style: .time).monospacedDigit().font(.caption).foregroundStyle(.secondary)
            .help("Son başarılı güncelleme")
        }
      }.padding(.horizontal, 6)
      if let error = state.warning {
        Label(
          (state.rows.isEmpty ? "" : "Eski veri · ") + error,
          systemImage: "exclamationmark.triangle"
        ).font(.caption).foregroundStyle(.orange).padding(6)
      } else if state.rows.isEmpty {
        Text("Kota alınıyor…").font(.caption).foregroundStyle(.secondary).padding(6)
      }
      if let resets = state.resets {
        Label {
          VStack(alignment: .leading, spacing: 2) {
            Text("\(resets.count) sıfırlama hakkı" + (resets.scope.map { " · " + $0 } ?? ""))
              .fontWeight(.medium)
            if let expiry = resets.expiry {
              Text("Son kullanma · " + stamp(expiry)).foregroundStyle(.secondary)
            }
          }
        } icon: {
          Image(systemName: "gift.fill")
        }.font(.caption).foregroundStyle(service.tint).padding(6)
          .help("Limitinizi istediğiniz zaman sıfırlamak için Codex’te kullanabilirsiniz")
      }
      ForEach(state.rows) { q in
        Button {
          select(q.id)
        } label: {
          Meter(q: q, stale: state.warning != nil)
        }.buttonStyle(.plain).help("Kullanım geçmişi")
      }
    }.padding(.horizontal, 8).padding(.top, 10).padding(.bottom, 6)
      .background(.background.opacity(0.55), in: RoundedRectangle(cornerRadius: 16))
      .overlay(RoundedRectangle(cornerRadius: 16).strokeBorder(.primary.opacity(0.065)))
  }
}
struct HistoryView: View {
  @ObservedObject var monitor: Monitor
  let q: Quota
  @State private var period = Period.day
  @State private var focus: Date?
  var scope: String {
    let limit = q.window == "Haftalık" ? "haftalık limit" : "“" + q.title + "” limiti"
    return (q.model.isEmpty || q.window != "Haftalık" ? "" : q.model + " · ") + limit
  }
  func label(_ date: Date) -> String {
    switch period {
    case .day:
      return date.formatted(
        .dateTime.hour(.twoDigits(amPM: .omitted)).locale(Locale(identifier: "tr_TR")))
    case .week:
      return date.formatted(.dateTime.weekday(.abbreviated).locale(Locale(identifier: "tr_TR")))
    case .month: return String(Calendar.current.component(.day, from: date))
    }
  }
  var body: some View {
    let bins = (try? monitor.history?.bins(q.id, period: period)) ?? []
    let peak = max(1, bins.map(\.delta).max() ?? 0)
    let total = bins.reduce(0) { $0 + $1.delta }
    VStack(alignment: .leading, spacing: 14) {
      Picker("Limit", selection: $monitor.selected) {
        ForEach(monitor.rows.charted) { item in
          Text(item.service.rawValue + " · " + item.title).tag(Optional(item.id))
        }
      }.labelsHidden().frame(maxWidth: .infinity)
      Picker("Dönem", selection: $period) {
        ForEach(Period.allCases, id: \.self) { Text($0.rawValue) }
      }.pickerStyle(.segmented).labelsHidden()
      VStack(alignment: .leading, spacing: 12) {
        Text(period.current + " kullanılan · " + scope).foregroundStyle(.secondary).lineLimit(2)
        HStack(alignment: .firstTextBaseline, spacing: 6) {
          Text(percent(total)).font(.system(size: 24, weight: .semibold, design: .rounded))
          if total > 100 {
            Text("≈ " + (total / 100).formatted(.number.precision(.fractionLength(1)))
              + " tam limit").foregroundStyle(.secondary)
          }
        }
        HStack(alignment: .bottom, spacing: 2) {
          ForEach(Array(bins.enumerated()), id: \.offset) { i, b in
            VStack(spacing: 6) {
              Image(systemName: "arrow.clockwise").font(.system(size: 8)).opacity(
                b.resets > 0 ? 1 : 0)
              if period == .week {
                Text(b.observed ? percent(b.delta.rounded()) : "–").font(.system(size: 10))
                  .monospacedDigit().foregroundStyle(.secondary).fixedSize()
              }
              RoundedRectangle(cornerRadius: 4).fill(.primary.opacity(b.observed ? 0.09 : 0.03))
                .frame(height: 142)
                .overlay(alignment: .bottom) {
                  RoundedRectangle(cornerRadius: 4).fill(q.service.tint).frame(
                    height: 142 * b.delta / peak)
                }
                .opacity(focus == nil || focus == b.id ? 1 : 0.65)
              Text(label(b.id)).font(.system(size: 9)).fixedSize().opacity(
                period == .week || i % (period == .day ? 4 : 5) == 0 ? 1 : 0
              ).frame(width: 1)
            }.frame(maxWidth: .infinity).contentShape(Rectangle()).onHover { inside in
              focus = inside ? b.id : nil
            }
          }
        }
        if let bin = bins.first(where: { $0.id == focus }) {
          Text(stamp(bin.id) + " · " + (bin.observed ? percent(bin.delta) : "Ölçüm yok"))
        } else {
          Text("Yenilenme sayısı · \(bins.reduce(0){$0+$1.resets})")
        }
      }.padding(16).background(.background.opacity(0.55), in: RoundedRectangle(cornerRadius: 16))
      Text(
        "%100, limitin tamamıdır. 5 saatlik ve günlük kullanım, bağlı olduğu haftalık limit üzerinden gösterilir. ↻ işareti limitin yenilendiği aralığı gösterir."
      ).font(.callout).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
    }.padding(4)
  }
}
struct Widget: View {
  @ObservedObject var monitor: Monitor
  let pin: () -> Void
  @State private var login = SMAppService.mainApp.status == .enabled
  @Environment(\.accessibilityReduceMotion) var reduce
  var current: Quota? {
    guard let q = monitor.rows.first(where: { $0.id == monitor.selected }) else { return nil }
    return q.isShort ? monitor.rows.weekly(for: q) ?? q : q
  }
  func icon(_ name: String, _ help: String, _ action: @escaping () -> Void) -> some View {
    Button(action: action) {
      Image(systemName: name).frame(width: 25, height: 25).contentShape(Rectangle())
    }.buttonStyle(.plain).help(help).accessibilityLabel(help)
  }
  var body: some View {
    VStack(spacing: 9) {
      HStack(spacing: 4) {
        if current != nil { icon("chevron.left", "Geri") { monitor.selected = nil } }
        Text(current == nil ? "AI Usage" : "Geçmiş").font(
          .system(size: 18, weight: .bold, design: .rounded))
        Spacer()
        icon("chart.bar.xaxis", "Kullanım geçmişi") {
          monitor.selected = current == nil ? monitor.rows.charted.first?.id : nil
        }.disabled(monitor.rows.isEmpty)
        icon(monitor.pinned ? "pin.fill" : "pin", "Sağ üste sabitle", pin).foregroundStyle(
          monitor.pinned ? Color.accentColor : Color.primary)
        icon("arrow.clockwise", "Yenile") { monitor.refresh(manual: true) }.disabled(monitor.busy)
          .keyboardShortcut("r")
        Menu {
          Toggle(
            "Oturum açıldığında başlat",
            isOn: Binding(
              get: { login },
              set: { value in
                do {
                  if value {
                    try SMAppService.mainApp.register()
                  } else {
                    try SMAppService.mainApp.unregister()
                  }
                  if SMAppService.mainApp.status == .requiresApproval {
                    SMAppService.openSystemSettingsLoginItems()
                  }
                } catch { monitor.problem = "Başlangıç ayarı değiştirilemedi" }
                login = SMAppService.mainApp.status == .enabled
              }))
          Button("Bildirim ayarları") {
            NSWorkspace.shared.open(
              URL(string: "x-apple.systempreferences:com.apple.Notifications-Settings.extension")!)
          }
          Divider()
          Button("Çık") { NSApp.terminate(nil) }.keyboardShortcut("q")
        } label: {
          Image(systemName: "ellipsis.circle")
        }.menuStyle(.borderlessButton).menuIndicator(.hidden).fixedSize()
      }.font(.system(size: 14, weight: .medium)).padding(.horizontal, 5)
      ScrollView {
        if let current {
          HistoryView(monitor: monitor, q: current)
        } else {
          VStack(spacing: 9) {
            ForEach(Service.allCases) { s in
              Card(service: s, state: monitor.states[s] ?? Snapshot()) { id in
                let q = monitor.rows.first { $0.id == id }
                monitor.selected =
                  q.flatMap { $0.isShort ? monitor.rows.weekly(for: $0)?.id : nil } ?? id
              }
            }
          }
        }
      }.scrollIndicators(.never)
      HStack(spacing: 5) {
        if monitor.busy {
          ProgressView().controlSize(.mini)
          Text("Güncelleniyor…")
        } else if let date = monitor.states.values.compactMap(\.date).max() {
          Text("Son güncelleme")
          Text(date.formatted(date: .omitted, time: .standard)).monospacedDigit()
        }
        Spacer()
        if let issue = monitor.problem {
          Text(issue).foregroundStyle(.orange)
        } else {
          Label("2 dk · Claude 6 dk", systemImage: "arrow.triangle.2.circlepath")
        }
      }.font(.caption).foregroundStyle(.secondary).padding(.horizontal, 6)
    }.padding(13).background(.ultraThinMaterial, in: RoundedRectangle(cornerRadius: 22))
      .overlay(RoundedRectangle(cornerRadius: 22).strokeBorder(.white.opacity(0.18)))
      .animation(reduce ? nil : .easeInOut(duration: 0.2), value: current != nil)
  }
}
