import SwiftUI

func effortTitle(_ value: String) -> String {
  switch value {
  case "none": return "Kapalı"
  case "minimal": return "En düşük"
  case "low": return "Düşük"
  case "medium": return "Orta"
  case "high": return "Yüksek"
  case "xhigh": return "Çok yüksek"
  case "max": return "En yüksek"
  default: return value
  }
}

struct FieldLabel: View {
  let title: String
  var tool: Tool?
  var body: some View {
    HStack(spacing: 5) {
      if let tool { Circle().fill(tool.service.accent).frame(width: 6, height: 6) }
      Text(title).lineLimit(1).truncationMode(.middle)
      Spacer(minLength: 0)
      Image(systemName: "chevron.down").font(.system(size: 9, weight: .semibold))
        .foregroundStyle(Color.quiet)
    }.padding(.horizontal, 7).frame(height: 26)
  }
}

private struct RoleRow: View {
  @ObservedObject var store: RolesStore
  let job: String
  let empty: String
  let tools: [Tool]
  let role: Role?
  var hideMax = false
  let set: (Role?) -> Void

  func efforts(_ option: ModelOption?) -> [String] {
    (option?.efforts ?? []).filter { !hideMax || $0 != "max" }
  }
  func choose(_ option: ModelOption) {
    let levels = efforts(option)
    let keep = [role?.effort, option.preferred].compactMap { $0 }.first(where: levels.contains)
    set(Role(tool: option.tool, model: option.id, effort: keep ?? levels.first))
  }

  var body: some View {
    let name = role.map { store.option($0)?.name ?? $0.model } ?? empty
    HStack(spacing: 6) {
      Text(job).frame(width: 72, alignment: .leading)
      Menu {
        Button {
          set(nil)
        } label: {
          if role == nil { Label(empty, systemImage: "checkmark") } else { Text(empty) }
        }
        ForEach(tools, id: \.self) { tool in
          Section(tool.name) {
            ForEach(store.options(tool)) { option in
              Button {
                choose(option)
              } label: {
                if role?.tool == tool && role?.model == option.id {
                  Label(option.name, systemImage: "checkmark")
                } else {
                  Text(option.name)
                }
              }
            }
          }
        }
      } label: {
        FieldLabel(title: name, tool: role?.tool)
          .foregroundStyle(role == nil ? Color.quiet : .ink)
      }.panelMenu(field: true).help(name)
        .accessibilityLabel(job + ", model").accessibilityValue(name)
      Group {
        if let role, !efforts(store.option(role)).isEmpty {
          let levels = efforts(store.option(role))
          let value =
            role.effort.flatMap { levels.contains($0) ? effortTitle($0) : nil } ?? "Varsayılan"
          Menu {
            ForEach(levels, id: \.self) { level in
              Button {
                set(Role(tool: role.tool, model: role.model, effort: level))
              } label: {
                if level == role.effort {
                  Label(effortTitle(level), systemImage: "checkmark")
                } else {
                  Text(effortTitle(level))
                }
              }
            }
          } label: {
            FieldLabel(title: value).font(.system(size: 11))
          }.panelMenu(field: true).help("Düşünme düzeyi, " + value)
            .accessibilityLabel(job + ", düşünme düzeyi").accessibilityValue(value)
        } else {
          Text("—").foregroundStyle(Color.quiet).accessibilityHidden(true)
        }
      }.frame(width: 89)
    }
  }
}

struct TeamView: View {
  @ObservedObject var store: RolesStore
  @AppStorage("rolesPanel") private var panel = Tool.claude
  func addFolder() {
    let dialog = NSOpenPanel()
    dialog.canChooseDirectories = true
    dialog.canChooseFiles = false
    dialog.prompt = "Hariç tut"
    NSApp.activate(ignoringOtherApps: true)
    guard dialog.runModal() == .OK, let path = dialog.url?.path else { return }
    store.update(.newChat) { if !$0.excluded.contains(path) { $0.excluded.append(path) } }
  }
  /// Gaining or losing a role changes the brain's instructions, which are read when a chat starts.
  func assign(_ part: WritableKeyPath<Team, Role?>, _ role: Role?) {
    let changes = (role == nil) != (store.config[panel][keyPath: part] == nil)
    store.update(changes ? .newChat : .nextJob) { $0[panel][keyPath: part] = role }
  }
  var body: some View {
    let team = store.config[panel]
    VStack(alignment: .leading, spacing: 0) {
      Toggle(
        isOn: Binding(
          get: { store.config.enabled }, set: { on in store.update(.newChat) { $0.enabled = on } })
      ) {
        HStack {
          Text("Ekip modu").font(.system(size: 13, weight: .semibold))
          Spacer()
          Text(store.config.enabled ? "Açık" : "Kapalı")
            .foregroundStyle(Color.quiet).font(.system(size: 11))
        }
      }.toggleStyle(.switch).frame(height: 38).accessibilityLabel("Ekip modu")
        .help("Kod işlerini seçtiğiniz modele otomatik devreder.")
      HStack(spacing: 6) {
        Text("Sohbet").foregroundStyle(Color.quiet).frame(width: 72, alignment: .leading)
        Segments(items: Tool.allCases, selection: $panel, title: { $0.name })
          .accessibilityElement(children: .contain).accessibilityLabel("Sohbet uygulaması")
      }.padding(.bottom, 8)
      VStack(spacing: 5) {
        RoleRow(
          store: store, job: "Planlar", empty: "Sohbet modeli", tools: [panel],
          role: team.brain, hideMax: panel == .claude
        ) { role in store.update(.newChat) { $0[panel].brain = role } }
        RoleRow(
          store: store, job: "Kodu yazar", empty: "Model seçin", tools: Tool.allCases,
          role: team.coder
        ) { assign(\.coder, $0) }
        RoleRow(
          store: store, job: "Kontrol eder", empty: "Kimse", tools: Tool.allCases,
          role: team.reviewer
        ) { assign(\.reviewer, $0) }
      }.padding(.bottom, 9)
      Rule()
      HStack {
        Text("Son işler").font(.system(size: 13, weight: .semibold)).accessibilityAddTraits(
          .isHeader)
        Spacer()
        folders
      }.frame(height: 32)
      JobsView().padding(.bottom, 7)
      Rule()
      Group {
        if let problem = store.problem {
          Label(problem, systemImage: "exclamationmark.triangle").foregroundStyle(Color.alarmText)
        } else if let reminder = store.reminder {
          Label(reminder.text, systemImage: "checkmark.circle").foregroundStyle(Color.ink)
        } else if store.config.enabled && team.coder == nil {
          Text("Başlamak için kodu yazacak modeli seçin.")
        } else {
          Text("Planlayan modelin yazması için “kendin yap” ekleyin.")
        }
      }.font(.system(size: 11)).foregroundStyle(Color.quiet)
        .fixedSize(horizontal: false, vertical: true)
        .frame(maxWidth: .infinity, minHeight: 40, alignment: .leading)
    }.onAppear { store.loadModels() }
  }

  var folders: some View {
    let count = store.config.excluded.count
    return Menu {
      Button("Klasör ekle…", action: addFolder)
      if count > 0 {
        Section("Yeniden kullanmak için seçin") {
          ForEach(store.config.excluded, id: \.self) { path in
            Button((path as NSString).abbreviatingWithTildeInPath) {
              store.update(.newChat) { $0.excluded.removeAll { $0 == path } }
            }
          }
        }
      }
    } label: {
      HStack(spacing: 5) {
        Image(systemName: "folder")
        Text(count == 0 ? "Tüm klasörler" : "\(count) klasör hariç")
        Image(systemName: "chevron.down").font(.system(size: 9, weight: .semibold))
      }.font(.system(size: 11)).foregroundStyle(Color.quiet)
        .padding(.horizontal, 5).frame(height: 24)
    }.panelMenu().fixedSize()
      .accessibilityLabel("Ekip modunun dışında kalan klasörler").accessibilityValue(
        "\(count) klasör"
      )
      .help("Ekip modunun dışında kalan klasörleri düzenleyin.")
  }
}

struct JobsView: View {
  static let file = RolesStore.folder.appendingPathComponent("jobs.jsonl")
  /// The end of the log is enough for the latest jobs.
  func load() -> [Job] {
    guard let handle = try? FileHandle(forReadingFrom: Self.file) else { return [] }
    defer { try? handle.close() }
    let size = (try? handle.seekToEnd()) ?? 0
    try? handle.seek(toOffset: size > 16384 ? size - 16384 : 0)
    return Job.recent((try? handle.readToEnd()) ?? Data())
  }
  func detail(_ job: Job, _ now: Date) -> String {
    let seconds = Int((job.end ?? now.timeIntervalSince1970) - job.start)
    let time = seconds < 60 ? "\(seconds) sn" : "\(seconds / 60) dk"
    switch job.state {
    case "running": return time
    case "done": return time
    case "cancelled": return "İptal edildi"
    default: return "Başarısız"
    }
  }
  var body: some View {
    TimelineView(.periodic(from: .now, by: 3)) { context in
      let jobs = load()
      VStack(alignment: .leading, spacing: 0) {
        if jobs.isEmpty {
          Text("Henüz iş yok.").foregroundStyle(Color.quiet).frame(height: 21)
        }
        ForEach(jobs) { job in
          let info =
            (job.role == "coder" ? "Kodlama" : "Kontrol")
            + (job.tokens.map { ", " + $0.formatted() + " token" } ?? "")
          HStack(spacing: 6) {
            Text((job.folder as NSString).lastPathComponent)
              .frame(width: 72, alignment: .leading)
            Text(job.model).foregroundStyle(Color.quiet)
              .frame(maxWidth: .infinity, alignment: .leading)
            HStack(spacing: 4) {
              if job.state == "done" {
                Image(systemName: "checkmark").accessibilityLabel("Tamamlandı")
              }
              if job.state == "running" {
                Image(systemName: "hourglass").accessibilityLabel("Çalışıyor")
              }
              Text(detail(job, context.date))
            }.foregroundStyle(job.state == "failed" ? Color.alarmText : .quiet)
              .frame(width: 89, alignment: .trailing)
          }.lineLimit(1).truncationMode(.middle).font(.system(size: 11)).frame(height: 21)
            .help([job.folder, job.model, info].joined(separator: "\n"))
            .accessibilityElement(children: .combine).accessibilityHint(info)
        }
      }
    }
  }
}
