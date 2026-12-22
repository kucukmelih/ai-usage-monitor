import AppKit
import Combine
import ServiceManagement
import SwiftUI
import UserNotifications

final class Panel: NSPanel {
  override var canBecomeKey: Bool { true }
  override func cancelOperation(_ sender: Any?) { orderOut(nil) }
}
@main @MainActor
final class App: NSObject, NSApplicationDelegate, NSWindowDelegate, UNUserNotificationCenterDelegate
{
  static func main() {
    if CommandLine.arguments.contains("--login-status") {
      switch SMAppService.mainApp.status {
      case .enabled: print("enabled")
      case .requiresApproval: print("requires approval")
      case .notRegistered: print("not registered")
      default: print("unavailable", SMAppService.mainApp.status.rawValue)
      }
      return
    }
    let app = NSApplication.shared
    let delegate = App()
    app.delegate = delegate
    withExtendedLifetime(delegate) { app.run() }
  }
  let monitor = Monitor()
  let roles = RolesStore()
  let local = LocalStore()
  var contentHeight: CGFloat = Layout.header
  let panel = Panel(
    contentRect: NSRect(x: 0, y: 0, width: Layout.width, height: Layout.header),
    styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
  var item: NSStatusItem!
  var subscription: AnyCancellable?
  func applicationDidFinishLaunching(_ notification: Notification) {
    NSApp.setActivationPolicy(.accessory)
    item = NSStatusBar.system.statusItem(withLength: NSStatusItem.squareLength)
    let button = item.button!
    button.image = Icon.status
    button.target = self
    button.action = #selector(toggle)
    button.toolTip = "AI Usage Monitor"
    panel.isOpaque = false
    panel.backgroundColor = .clear
    panel.hasShadow = true
    panel.level = .floating
    panel.hidesOnDeactivate = false
    panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]
    panel.delegate = self
    if !UserDefaults.standard.bool(forKey: "loginConfigured") {
      if SMAppService.mainApp.status == .notRegistered || SMAppService.mainApp.status == .notFound {
        do { try SMAppService.mainApp.register() } catch {
          monitor.problem = "Başlangıç ayarını kontrol edin"
        }
      }
      if SMAppService.mainApp.status == .enabled || SMAppService.mainApp.status == .requiresApproval
      {
        UserDefaults.standard.set(true, forKey: "loginConfigured")
      }
    }
    let host = NSHostingView(
      rootView: Widget(monitor: monitor, roles: roles, local: local, pin: { [weak self] in self?.pin() }) {
        [weak self] height in
        guard let self, height != self.contentHeight else { return }
        self.contentHeight = height
        // Resizing inside SwiftUI's own layout pass is not allowed.
        DispatchQueue.main.async { if self.panel.isVisible { self.place() } }
      })
    host.sizingOptions = []
    panel.contentView = host
    subscription = monitor.$busy.receive(on: RunLoop.main).sink { [weak self] busy in
      guard let self, !busy else { return }
      self.item.button?.toolTip = self.monitor.rows.map {
        $0.service.rawValue + " " + $0.limitName + " %" + number(100 - $0.used) + " kaldı"
      }.joined(separator: "\n")
    }
    let center = UNUserNotificationCenter.current()
    center.delegate = self
    center.requestAuthorization(options: [.alert, .sound]) { _, _ in }
    monitor.start()
    local.start { [weak self] in self?.panel.isVisible ?? false }
    if monitor.pinned || !UserDefaults.standard.bool(forKey: "introduced") {
      show()
      UserDefaults.standard.set(true, forKey: "introduced")
    }
    NSWorkspace.shared.notificationCenter.addObserver(
      self, selector: #selector(wake), name: NSWorkspace.didWakeNotification, object: nil)

  }
  nonisolated func userNotificationCenter(
    _ center: UNUserNotificationCenter, willPresent notification: UNNotification,
    withCompletionHandler completionHandler: @escaping (UNNotificationPresentationOptions) -> Void
  ) {
    completionHandler([.banner, .sound])
  }
  @objc func wake() {
    DispatchQueue.main.asyncAfter(deadline: .now() + 3) { self.monitor.refresh() }
  }
  func place() {
    guard let button = item.button, let window = button.window,
      let screen = window.screen ?? NSScreen.main
    else { return }
    let bounds = screen.visibleFrame
    let anchor = window.convertToScreen(button.convert(button.bounds, to: nil))
    let width = Layout.width
    let h = min(bounds.height - 20, contentHeight, Layout.maxHeight)
    let x =
      monitor.pinned
      ? bounds.maxX - width - 10
      : max(bounds.minX + 6, min(anchor.midX - width / 2, bounds.maxX - width - 6))
    let frame = NSRect(x: x.rounded(), y: bounds.maxY - h - 6, width: width, height: h)
    if frame != panel.frame { panel.setFrame(frame, display: true, animate: false) }
  }
  func show() {
    local.refresh()
    panel.contentView?.layoutSubtreeIfNeeded()
    place()
    panel.makeKeyAndOrderFront(nil)
  }
  @objc func toggle() { if panel.isVisible { panel.orderOut(nil) } else { show() } }
  func pin() {
    monitor.pinned.toggle()
    UserDefaults.standard.set(monitor.pinned, forKey: "pinned")
    place()
  }
  func windowDidResignKey(_ notification: Notification) {
    if !monitor.pinned { panel.orderOut(nil) }
  }
  func applicationDidChangeScreenParameters(_ notification: Notification) {
    if panel.isVisible { place() }
  }
}
