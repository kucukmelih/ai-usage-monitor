import SwiftUI

private struct ChoiceRow<Value: Hashable>: View {
  let title: String
  let hint: String
  let choices: [(Value, String)]
  let value: Value
  let set: (Value) -> Void

  var body: some View {
    let name = choices.first { $0.0 == value }?.1 ?? "\(value)"
    HStack(spacing: 6) {
      Text(title).frame(maxWidth: .infinity, alignment: .leading)
      Menu {
        ForEach(choices, id: \.0) { choice in
          Button {
            set(choice.0)
          } label: {
            if choice.0 == value {
              Label(choice.1, systemImage: "checkmark")
            } else {
              Text(choice.1)
            }
          }
        }
      } label: {
        FieldLabel(title: name)
      }.panelMenu(field: true).frame(width: 140)
        .accessibilityLabel(title).accessibilityValue(name)
    }.help(hint)
  }
}

struct LocalView: View {
  @ObservedObject var store: LocalStore
  @ObservedObject var roles: RolesStore

  func tokens(_ n: Int) -> String {
    n.formatted(.number.locale(Locale(identifier: "tr_TR"))) + " token"
  }
  func summary(_ status: LocalStatus) -> String {
    switch status.state {
    case .off: return "Kapalı"
    case .loading: return "Yükleniyor…"
    case .ready: return status.speed.map { "Açık, saniyede \($0) token" } ?? "Açık"
    case .other: return "Yerel uygulamasında açık"
    }
  }
  var body: some View {
    if let status = store.status {
      content(status)
    } else {
      Text("Qwen4 servisi kurulu değil. LocalLLM klasöründe “node servis/qwen4.mjs kur” çalıştırın.")
        .foregroundStyle(Color.quiet).fixedSize(horizontal: false, vertical: true)
        .textSelection(.enabled).frame(maxWidth: .infinity, alignment: .leading)
        .padding(.vertical, 14)
    }
  }
  @ViewBuilder func content(_ status: LocalStatus) -> some View {
    let s = status.settings
    let on = status.state == .ready || status.state == .loading
    VStack(alignment: .leading, spacing: 0) {
      HStack(spacing: 8) {
        VStack(alignment: .leading, spacing: 1) {
          Text("Qwen4 35B A3B").font(.system(size: 13, weight: .semibold))
          Text(summary(status)).font(.system(size: 11)).foregroundStyle(Color.quiet)
        }
        Spacer()
        if store.working || status.state == .loading { ProgressView().controlSize(.small) }
        Button {
          if on { store.stop() } else { store.launch() }
        } label: {
          Label(on ? "Durdur" : "Başlat", systemImage: on ? "stop.fill" : "play.fill")
            .font(.system(size: 12, weight: .medium)).padding(.horizontal, 10).frame(height: 26)
        }.buttonStyle(PressStyle(field: true)).disabled(store.working || status.state == .other)
          .opacity(store.working || status.state == .other ? 0.5 : 1)
      }.frame(height: 50)
      Rule()
      VStack(spacing: 5) {
        ChoiceRow(
          title: "Hafıza", hint: "Bir seferde görebildiği metin. Büyüdükçe daha çok bellek ister.",
          choices: [4096, 8192, 12288, 16384, 24576, 32768].map { ($0, tokens($0)) }, value: s.ctx
        ) { v in store.update { $0.ctx = v } }
        ChoiceRow(
          title: "Cevap sınırı", hint: "Bir cevabın en çok uzunluğu. Hafızanın yarısını geçemez.",
          choices: [1024, 2048, 3072, 4096, 8192, 16384].filter { $0 <= s.ctx / 2 }.map {
            ($0, tokens($0))
          }, value: s.maxOutput
        ) { v in store.update { $0.maxOutput = v } }
        ChoiceRow(
          title: "Düşünme", hint: "Cevaptan önce düşünür. Açıkken belirgin biçimde yavaşlar.",
          choices: ["off", "low", "high", "xhigh"].map {
            ($0, $0 == "off" ? "Kapalı" : effortTitle($0))
          }, value: s.effort
        ) { v in store.update { $0.effort = v } }
        ChoiceRow(
          title: "Sıcaklık", hint: "Düşük değer daha tutarlı, yüksek değer daha çeşitli yazar.",
          choices: [(nil, "Otomatik"), (0.2, "0,2 tutarlı"), (0.7, "0,7 dengeli"), (1, "1 çeşitli")],
          value: s.temperature
        ) { v in store.update { $0.temperature = v } }
        ChoiceRow(
          title: "Hızlandırma (MTP)", hint: "Yaklaşık %20 daha hızlı, ama belleği daha çok zorlar.",
          choices: [(false, "Kapalı"), (true, "Açık")], value: s.mtp
        ) { v in store.update { $0.mtp = v } }
        ChoiceRow(
          title: "Boşta kalınca kapat", hint: "Bu süre soru gelmezse model bellekten çıkar.",
          choices: [(10, "10 dakika"), (30, "30 dakika"), (60, "1 saat"), (0, "Hiçbir zaman")],
          value: s.idle
        ) { v in store.update { $0.idle = v } }
      }.padding(.vertical, 9).disabled(store.working)
      Rule()
      Toggle(
        isOn: Binding(
          get: { roles.config.local == true },
          set: { on in roles.update(.newChat) { $0.local = on } })
      ) {
        VStack(alignment: .leading, spacing: 1) {
          Text("Claude ve Codex kullansın")
          Text("Özet ve çeviri gibi basit işler için").font(.system(size: 11))
            .foregroundStyle(Color.quiet)
        }.frame(maxWidth: .infinity, alignment: .leading)
      }.toggleStyle(.switch).frame(height: 46).accessibilityLabel("Claude ve Codex kullansın")
      Rule()
      footer(status).font(.system(size: 11)).foregroundStyle(Color.quiet)
        .frame(maxWidth: .infinity, minHeight: 40, alignment: .leading)
    }
  }
  @ViewBuilder func footer(_ status: LocalStatus) -> some View {
    if let problem = store.problem ?? status.error ?? roles.problem {
      Label(problem, systemImage: "exclamationmark.triangle").foregroundStyle(Color.alarmText)
        .fixedSize(horizontal: false, vertical: true)
    } else if let active = status.active, active != status.settings {
      HStack {
        Text("Değişiklikler yeniden başlatınca geçerli.").foregroundStyle(Color.ink)
        Spacer(minLength: 4)
        Button {
          store.restart()
        } label: {
          Text("Yeniden başlat").fontWeight(.medium).foregroundStyle(Color.ink)
            .padding(.horizontal, 7).frame(height: 24)
        }.buttonStyle(PressStyle(field: true)).disabled(store.working)
      }
    } else if let reminder = roles.reminder {
      Label(reminder.text, systemImage: "checkmark.circle").foregroundStyle(Color.ink)
    } else if status.state == .other {
      Text("Buradan başlatmak için önce Yerel uygulamasını kapatın.")
    } else {
      Text("Model açıkken yaklaşık 9 GB bellek kullanır.")
    }
  }
}
