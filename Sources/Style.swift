import SwiftUI

enum Layout {
  static let width: CGFloat = 324
  static let inset: CGFloat = 14
  static let header: CGFloat = 44
  static let maxHeight: CGFloat = 560
}

extension Color {
  init(light: UInt32, dark: UInt32) {
    self.init(
      nsColor: NSColor(name: nil) { appearance in
        let hex = appearance.bestMatch(from: [.aqua, .darkAqua]) == .darkAqua ? dark : light
        return NSColor(
          srgbRed: CGFloat(hex >> 16 & 255) / 255, green: CGFloat(hex >> 8 & 255) / 255,
          blue: CGFloat(hex & 255) / 255, alpha: 1)
      })
  }
  static let sheet = Color(light: 0xFCFCFD, dark: 0x222326)
  static let ink = Color(light: 0x1E2026, dark: 0xF5F5F7)
  static let quiet = Color(light: 0x555B67, dark: 0xBBC0CB)
  static let alarmText = Color(light: 0xAD2B24, dark: 0xFF9991)
  static let track = Color(light: 0xE9EAEE, dark: 0x303237)
  static let selected = Color(light: 0xFFFFFF, dark: 0x51545C)
  static let line = Color.ink.opacity(0.13)
}

extension Service {
  var accent: Color {
    switch self {
    case .claude: return Color(light: 0xCB623B, dark: 0xF69469)
    case .codex: return Color(light: 0x15836F, dark: 0x50CAAB)
    case .agy: return Color(light: 0x4169C9, dark: 0x89A9FF)
    }
  }
  var title: String {
    switch self {
    case .claude: return "Claude"
    case .codex: return "Codex"
    case .agy: return "Antigravity"
    }
  }
}

struct Rule: View {
  @Environment(\.displayScale) private var scale
  var body: some View { Color.line.frame(height: 1 / scale).accessibilityHidden(true) }
}

struct PressStyle: ButtonStyle {
  var field = false

  func makeBody(configuration: Configuration) -> some View {
    Face(configuration: configuration, field: field)
  }

  private struct Face: View {
    let configuration: ButtonStyleConfiguration
    let field: Bool
    @Environment(\.isFocused) private var focused
    @State private var hover = false

    var body: some View {
      let shape = RoundedRectangle(cornerRadius: 6, style: .continuous)
      configuration.label
        .background(
          Color.ink.opacity(configuration.isPressed ? 0.10 : hover ? 0.08 : field ? 0.035 : 0),
          in: shape
        )
        .overlay {
          if focused {
            shape.strokeBorder(Color(nsColor: .keyboardFocusIndicatorColor), lineWidth: 2)
          } else if field {
            shape.strokeBorder(Color.line, lineWidth: 1)
          }
        }
        .contentShape(Rectangle())
        .onHover { hover = $0 }
    }
  }
}

/// The same keyboard-accessible selector is used for tabs and chat providers.
struct Segments<Item: Hashable>: View {
  let items: [Item]
  @Binding var selection: Item
  let title: (Item) -> String

  var body: some View {
    HStack(spacing: 2) {
      ForEach(items, id: \.self) { item in
        let active = item == selection
        Button {
          selection = item
        } label: {
          Text(title(item)).font(.system(size: 12, weight: active ? .semibold : .medium))
            .foregroundStyle(active ? Color.ink : .quiet)
            .frame(maxWidth: .infinity).frame(height: 24)
            .background {
              if active {
                RoundedRectangle(cornerRadius: 5, style: .continuous).fill(Color.selected)
                  .shadow(color: .black.opacity(0.12), radius: 1, y: 1)
              }
            }
        }.buttonStyle(PressStyle()).accessibilityAddTraits(active ? .isSelected : [])
      }
    }.padding(2).background(Color.track, in: RoundedRectangle(cornerRadius: 7))
  }
}

extension View {
  func panelMenu(field: Bool = false) -> some View {
    menuStyle(.button).menuIndicator(.hidden).buttonStyle(PressStyle(field: field))
  }
}
