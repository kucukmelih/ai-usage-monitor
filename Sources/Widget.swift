import ServiceManagement
import SwiftUI

func number(_ x: Double) -> String { x.formatted(.number.precision(.fractionLength(0))) }

private let localTime = Date.FormatStyle(locale: Locale(identifier: "tr_TR")).hour().minute()
private func stamp(_ date: Date, full: Bool = false) -> String {
  if full { return date.formatted(localTime.day().month(.wide).year().second()) }
  return date.formatted(
    Calendar.current.isDateInToday(date) ? localTime : localTime.day().month(.abbreviated))
}

private func span(_ seconds: TimeInterval) -> String {
  guard seconds > 0 else { return "Bekleniyor" }
  let minutes = Int(ceil(seconds / 60))
  if minutes >= 1440 { return "\(minutes / 1440) gün \(minutes / 60 % 24) sa" }
  if minutes < 60 { return "\(minutes) dk" }
  return "\(minutes / 60) sa" + (minutes % 60 > 0 ? " \(minutes % 60) dk" : "")
}

extension Quota {
  var limitName: String { model.isEmpty ? window : model + ", " + window }
}

private enum Column {
  static let reset: CGFloat = 94
  static let left: CGFloat = 50
}

private struct LimitRow: View {
  let q: Quota
  let stale: Bool
  let now: Date
  @AppStorage("showsUsed") private var showsUsed = false

  var body: some View {
    let left = 100 - q.used
    let shown = showsUsed ? q.used : left
    let low = left <= 10
    let tint: Color = stale ? .quiet : low ? .alarmText : q.service.accent
    let duration = q.reset.map { span($0.timeIntervalSince(now)) } ?? "—"
    let reset =
      q.reset.map { "Yenilenme " + stamp($0, full: true) } ?? "Yenilenme zamanı bilinmiyor"
    VStack(alignment: .leading, spacing: 0) {
      if !q.model.isEmpty {
        Text(q.model).fontWeight(.medium).lineLimit(2).truncationMode(.middle)
          .fixedSize(horizontal: false, vertical: true).padding(.top, 5)
      }
      HStack(spacing: 0) {
        Text(q.window).lineLimit(1).frame(maxWidth: .infinity, alignment: .leading)
        HStack(spacing: 2) {
          ForEach(0..<10, id: \.self) { i in
            RoundedRectangle(cornerRadius: 1.5)
              .fill(Color.ink.opacity(0.12))
              .frame(width: 6, height: 10)
              .overlay(alignment: .leading) {
                // Half steps keep partial units legible on non-Retina displays.
                let halves = min(2, max(0, (shown / 5).rounded() - Double(i * 2)))
                Rectangle().fill(tint).frame(width: 3 * halves)
              }.clipShape(RoundedRectangle(cornerRadius: 1.5))
          }
        }
        Text("%" + number(shown)).font(.system(size: 13, weight: .semibold))
          .foregroundStyle(low ? Color.alarmText : .ink)
          .frame(width: Column.left, alignment: .trailing)
        Text(duration).foregroundStyle(Color.quiet).frame(width: Column.reset, alignment: .trailing)
      }.frame(height: 23)
      if low {
        HStack(spacing: 5) {
          Image(systemName: "exclamationmark.triangle.fill")
          Text(left == 0 ? "Tükendi" : "Az kaldı").fontWeight(.semibold)
        }.font(.system(size: 11)).foregroundStyle(Color.alarmText)
          .padding(.bottom, 3)
      }
    }.help(q.limitName + "\n" + reset)
      .accessibilityElement(children: .ignore)
      .accessibilityLabel(q.service.title + ", " + q.limitName)
      .accessibilityValue(
        [
          stale ? "Eski veri" : nil, low ? "Kota uyarısı" : nil,
          "Yüzde " + number(shown) + (showsUsed ? " kullanıldı" : " kaldı"), duration == "—" ? nil : duration, reset,
        ].compactMap { $0 }.joined(separator: ". "))
  }
}

private struct UsageGroup: View {
  let service: Service
  let state: Snapshot
  let now: Date
  @AppStorage("showsUsed") private var showsUsed = false

  var body: some View {
    VStack(alignment: .leading, spacing: 0) {
      HStack(spacing: 0) {
        Text(service.title).font(.system(size: 13, weight: .semibold))
          .foregroundStyle(Color.ink).accessibilityAddTraits(.isHeader)
          .help(state.date.map { "Son güncelleme " + stamp($0, full: true) } ?? service.title)
        if let resets = state.resets {
          let detail =
            (["Codex’te kullanabilirsiniz."]
            + [
              resets.scope.map { "Kapsamı " + $0 + "." },
              resets.expiry.map { "Son kullanım " + stamp($0, full: true) },
            ].compactMap { $0 })
            .joined(separator: " ")
          Text("\(resets.count) sıfırlama hakkı").padding(.leading, 7)
            .help(detail).accessibilityHint(detail)
        }
        Spacer(minLength: 0)
        if !state.rows.isEmpty {
          Button {
            showsUsed.toggle()
          } label: {
            HStack(spacing: 4) {
              Image(systemName: "arrow.left.arrow.right").font(.system(size: 8, weight: .semibold))
              Text(showsUsed ? "Kullanılan" : "Kalan")
            }.padding(.horizontal, 5).frame(height: 24)
          }.buttonStyle(PressStyle()).padding(.trailing, -5)
            .help(showsUsed ? "Kalanı göster" : "Kullanılanı göster")
            .accessibilityLabel(showsUsed ? "Kullanılan" : "Kalan")
            .accessibilityHint(showsUsed ? "Kalanı gösterir" : "Kullanılanı gösterir")
          Text("Yenilenme").frame(width: Column.reset, alignment: .trailing)
        }
      }.font(.system(size: 11)).foregroundStyle(Color.quiet).frame(height: 22)
      if let warning = state.warning {
        let message =
          state.retry.map { "Sorgu sınırına ulaşıldı. \(stamp($0)) sonrası tekrar denenecek." }
          ?? warning
        Label(
          (state.rows.isEmpty ? "" : "Eski veri. ") + message,
          systemImage: "exclamationmark.triangle"
        )
        .font(.system(size: 11)).foregroundStyle(Color.alarmText)
        .fixedSize(horizontal: false, vertical: true).padding(.vertical, 3)
      } else if state.rows.isEmpty {
        Text("Limitler alınıyor…").foregroundStyle(Color.quiet).frame(height: 23)
      }
      ForEach(state.rows) { q in
        LimitRow(q: q, stale: state.warning != nil, now: now)
      }
    }.padding(.vertical, 8)
  }
}

/// The local model has no quota, so its group shows the tokens it has processed.
private struct LocalUsage: View {
  let status: LocalStatus

  func row(_ title: String, _ count: LocalStatus.Count) -> some View {
    HStack(spacing: 0) {
      Text(title).frame(maxWidth: .infinity, alignment: .leading)
      Text(count.input.formatted(.number.locale(Locale(identifier: "tr_TR"))))
        .font(.system(size: 13, weight: .semibold)).frame(width: 92, alignment: .trailing)
      Text(count.output.formatted(.number.locale(Locale(identifier: "tr_TR"))))
        .font(.system(size: 13, weight: .semibold))
        .frame(width: Column.reset, alignment: .trailing)
    }.frame(height: 23).accessibilityElement(children: .ignore)
      .accessibilityLabel("Qwen4, " + title)
      .accessibilityValue("\(count.input) token okudu, \(count.output) token yazdı")
  }
  var body: some View {
    VStack(alignment: .leading, spacing: 0) {
      HStack(spacing: 0) {
        Text("Qwen4").font(.system(size: 13, weight: .semibold)).foregroundStyle(Color.ink)
          .accessibilityAddTraits(.isHeader)
        if status.state == .ready { Text("Açık").padding(.leading, 7) }
        Spacer(minLength: 0)
        Text("Okunan token").frame(width: 92, alignment: .trailing)
        Text("Yazılan token").frame(width: Column.reset, alignment: .trailing)
      }.font(.system(size: 11)).foregroundStyle(Color.quiet).frame(height: 22)
      row("Bugün", status.usage.today)
      row("Toplam", status.usage.total)
    }.padding(.vertical, 8)
  }
}

private struct UsageView: View {
  @ObservedObject var monitor: Monitor
  @ObservedObject var local: LocalStore
  var body: some View {
    TimelineView(.periodic(from: .now, by: 30)) { context in
      VStack(alignment: .leading, spacing: 0) {
        let dates = monitor.services.compactMap { monitor.states[$0]?.date }
        ForEach(monitor.services) { service in
          UsageGroup(
            service: service, state: monitor.states[service] ?? Snapshot(), now: context.date)
          if service != monitor.services.last || local.status != nil || !dates.isEmpty {
            Rule()
          }
        }
        if let status = local.status {
          LocalUsage(status: status)
          if !dates.isEmpty { Rule() }
        }
        if let problem = monitor.problem {
          Text(problem).foregroundStyle(Color.alarmText).fixedSize(
            horizontal: false, vertical: true
          )
          .padding(.vertical, 6)
        }
        if let date = dates.max() {
          HStack {
            Text("Son güncelleme")
            Spacer()
            Text(stamp(date))
          }.foregroundStyle(Color.quiet).font(.system(size: 11)).frame(height: 30)
            .help(
              monitor.services.compactMap { service in
                monitor.states[service]?.date.map { service.title + " " + stamp($0, full: true) }
              }.joined(separator: "\n"))
        }
      }
    }
  }
}

enum Tab: String, CaseIterable {
  case usage = "Kullanım"
  case team = "Ekip"
  case local = "Yerel"
}

struct Widget: View {
  @ObservedObject var monitor: Monitor
  @ObservedObject var roles: RolesStore
  @ObservedObject var local: LocalStore
  let pin: () -> Void
  let resize: (CGFloat) -> Void
  @AppStorage("tab") private var tab = Tab.usage
  @State private var login = SMAppService.mainApp.status == .enabled
  @Environment(\.accessibilityReduceMotion) private var reduce

  var header: some View {
    HStack(spacing: 4) {
      Segments(items: Tab.allCases, selection: $tab, title: { $0.rawValue }).frame(width: 204)
      Spacer()
      Button {
        monitor.refresh(manual: true)
      } label: {
        Group {
          if monitor.busy && !reduce {
            ProgressView().controlSize(.small)
          } else {
            Image(systemName: monitor.busy ? "hourglass" : "arrow.clockwise")
          }
        }.frame(width: 28, height: 28)
      }.buttonStyle(PressStyle()).disabled(monitor.busy).keyboardShortcut("r").help("Yenile (⌘R)")
        .accessibilityLabel(monitor.busy ? "Yenileniyor" : "Yenile")
      menu
    }.font(.system(size: 14, weight: .medium)).padding(.horizontal, Layout.inset)
      .frame(height: Layout.header).overlay(alignment: .bottom) { Rule() }
  }
  var menu: some View {
    Menu {
      Toggle("Üstte sabit tut", isOn: Binding(get: { monitor.pinned }, set: { _ in pin() }))
      Toggle("Antigravity’yi göster", isOn: $monitor.showsAntigravity)
      Divider()
      Toggle("Oturum açıldığında başlat", isOn: Binding(get: { login }, set: setLogin))
      Button("Bildirim ayarları") {
        NSWorkspace.shared.open(
          URL(string: "x-apple.systempreferences:com.apple.Notifications-Settings.extension")!)
      }
      Divider()
      Button("Çık") { NSApp.terminate(nil) }.keyboardShortcut("q")
    } label: {
      Image(systemName: "ellipsis").frame(width: 28, height: 28).contentShape(Rectangle())
    }.panelMenu()
      .help("Seçenekler").accessibilityLabel("Seçenekler")
  }
  func setLogin(_ value: Bool) {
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
  }

  var body: some View {
    let outline = RoundedRectangle(cornerRadius: 13, style: .continuous)
    VStack(spacing: 0) {
      header
      ScrollView {
        VStack(spacing: 0) {
          switch tab {
          case .usage: UsageView(monitor: monitor, local: local)
          case .team: TeamView(store: roles)
          case .local: LocalView(store: local, roles: roles)
          }
        }.padding(.horizontal, Layout.inset).frame(maxWidth: .infinity)
          .fixedSize(horizontal: false, vertical: true)
          .onGeometryChange(for: CGFloat.self) {
            $0.size.height
          } action: {
            resize(Layout.header + ceil($0))
          }
      }.scrollBounceBehavior(.basedOnSize).id(tab)
    }.frame(width: Layout.width, alignment: .top)
      .font(.system(size: 12)).monospacedDigit().foregroundStyle(Color.ink)
      .background(Color.sheet).clipShape(outline).overlay(outline.strokeBorder(Color.line))
      .transaction { if reduce { $0.disablesAnimations = true } }
  }
}
