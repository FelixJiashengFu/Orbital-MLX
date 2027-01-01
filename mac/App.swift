import AppKit
import SwiftUI

@main
@MainActor
struct Application {
  private static let delegate = AppDelegate()
  static func main() {
    signal(SIGPIPE, SIG_IGN)
    let app = NSApplication.shared
    app.delegate = delegate
    app.setActivationPolicy(.regular)
    app.run()
  }
}

@MainActor final class AppDelegate: NSObject, NSApplicationDelegate, NSMenuDelegate {
  var window: NSWindow!
  var controller: Controller!
  var tray: NSStatusItem!
  let trayMenu = NSMenu()
  var isQA: Bool {
    #if QA
      return ProcessInfo.processInfo.environment["ORBITAL_QA"] != nil
    #else
      return false
    #endif
  }
  func applicationDidFinishLaunching(_ n: Notification) {
    let env = ProcessInfo.processInfo.environment
    let data = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)
      .first!.appendingPathComponent("Orbital MLX")
    let folder =
      isQA ? URL(fileURLWithPath: env["ORBITAL_QA"]!).appendingPathComponent("test-home") : data
    controller = Controller(home: folder, isTest: isQA)
    let content = NSHostingView(rootView: Workspace().environmentObject(controller))
    content.sizingOptions = []
    let size = NSSize(width: 1110, height: 755)
    window = NSWindow(
      contentRect: NSRect(origin: .zero, size: size),
      styleMask: [.titled, .closable, .miniaturizable, .resizable, .fullSizeContentView],
      backing: .buffered, defer: false)
    window.title = "Orbital MLX"
    window.titlebarAppearsTransparent = true
    window.titleVisibility = .hidden
    window.titlebarSeparatorStyle = .none
    window.isReleasedWhenClosed = false
    window.isMovableByWindowBackground = false
    window.appearance = NSAppearance(named: .aqua)
    window.backgroundColor = NSColor(srgbRed: 0.96, green: 0.97, blue: 0.99, alpha: 1)
    window.contentView = content
    window.minSize = NSSize(width: 1000, height: 675)
    if isQA || !window.setFrameUsingName("OrbitalRoot-1") { window.center() }
    if !isQA { window.setFrameAutosaveName("OrbitalRoot-1") }
    buildMenu()
    if !isQA {
      tray = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
      tray.button?.image = NSImage(
        systemSymbolName: "atom", accessibilityDescription: "Orbital MLX")
      tray.button?.toolTip = "Orbital MLX"
      trayMenu.delegate = self
      tray.menu = trayMenu
      present()
    }
    controller.boot()
    #if QA
      if isQA { Task { @MainActor in await self.testFlow() } }
    #endif
  }
  func item(_ title: String, _ action: Selector, _ key: String = "") -> NSMenuItem {
    let i = NSMenuItem(title: title, action: action, keyEquivalent: key)
    i.target = self
    return i
  }
  func buildMenu() {
    let main = NSMenu()
    func submenu(_ name: String) -> NSMenu {
      let m = NSMenu(title: name)
      let it = NSMenuItem(title: name, action: nil, keyEquivalent: "")
      it.submenu = m
      main.addItem(it)
      return m
    }
    let a = submenu("Orbital MLX")
    a.addItem(
      withTitle: "关于 Orbital MLX",
      action: #selector(NSApplication.orderFrontStandardAboutPanel(_:)), keyEquivalent: "")
    a.addItem(item("在 GitHub 上点星…", #selector(starProject)))
    a.addItem(item("设置…", #selector(settings), ","))
    a.addItem(.separator())
    a.addItem(
      withTitle: "隐藏 Orbital MLX", action: #selector(NSApplication.hide(_:)), keyEquivalent: "h")
    a.addItem(
      withTitle: "退出 Orbital MLX", action: #selector(NSApplication.terminate(_:)),
      keyEquivalent: "q")
    let edit = submenu("编辑")
    for (title, selector, key) in [
      ("撤销", "undo:", "z"), ("重做", "redo:", "Z"), ("剪切", "cut:", "x"), ("复制", "copy:", "c"),
      ("粘贴", "paste:", "v"), ("全选", "selectAll:", "a"),
    ] {
      edit.addItem(withTitle: title, action: NSSelectorFromString(selector), keyEquivalent: key)
    }
    let w = submenu("窗口")
    w.addItem(item("打开 Orbital MLX", #selector(present), "0"))
    w.addItem(
      withTitle: "最小化", action: #selector(NSWindow.performMiniaturize(_:)), keyEquivalent: "m")
    w.addItem(
      withTitle: "关闭窗口，保留服务", action: #selector(NSWindow.performClose(_:)), keyEquivalent: "w")
    NSApp.windowsMenu = w
    NSApp.mainMenu = main
  }
  func menuNeedsUpdate(_ menu: NSMenu) {
    menu.removeAllItems()
    let s = controller.snap
    let desc = (s?.started == true ? "API 服务已开" : "API 服务已关") + (s?.exposed == true ? " · HTTPS" : "")
    menu.addItem(withTitle: desc, action: nil, keyEquivalent: "")
    if let h = controller.metrics, !h.loaded.isEmpty {
      menu.addItem(withTitle: h.loaded, action: nil, keyEquivalent: "")
    }
    menu.addItem(.separator())
    menu.addItem(item("打开 Orbital MLX", #selector(present)))
    menu.addItem(item("对话", #selector(chat)))
    menu.addItem(item("密钥与直连", #selector(keys)))
    menu.addItem(item(s?.started == true ? "停止本机服务…" : "启动本机服务", #selector(toggle)))
    menu.addItem(.separator())
    menu.addItem(
      withTitle: "退出并停止服务", action: #selector(NSApplication.terminate(_:)), keyEquivalent: "q")
  }
  @objc func starProject() {
    if let url = URL(string: "https://github.com/FelixJiashengFu/Orbital-MLX") {
      NSWorkspace.shared.open(url)
    }
  }
  @objc func settings() {
    controller.page = .settings
    present()
  }
  @objc func keys() {
    controller.page = .access
    present()
  }
  @objc func chat() {
    controller.page = .chat
    present()
  }
  @objc func toggle() {
    present()
    if controller.snap?.started == true { controller.stop() } else { controller.start() }
  }
  @objc func present() {
    window.makeKeyAndOrderFront(nil)
    NSApp.activate(ignoringOtherApps: true)
  }
  func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool
  {
    present()
    return true
  }
  func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool { false }
  func applicationShouldTerminate(_ sender: NSApplication) -> NSApplication.TerminateReply {
    guard let controller, !controller.shuttingDown else { return .terminateNow }
    controller.quit()
    return .terminateNow
  }
}
