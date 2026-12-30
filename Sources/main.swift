import Cocoa
import SwiftUI

final class Delegate: NSObject, NSApplicationDelegate, NSWindowDelegate {
  let model = Store()
  var item: NSStatusItem!
  var window: NSWindow!
  let popup = NSPopover()
  var previewIndex = 0
  func applicationDidFinishLaunching(_ notification: Notification) {
    model.start()
    item = NSStatusBar.system.statusItem(withLength: NSStatusItem.squareLength)
    let symbol = NSImage(systemSymbolName: "chart.bar.fill", accessibilityDescription: "Staggert")
    symbol?.isTemplate = true
    item.button?.image = symbol
    item.button?.toolTip = "Staggert • Startup apps"
    item.button?.target = self
    item.button?.action = #selector(toggle)
    item.button?.sendAction(on: [.leftMouseUp, .rightMouseUp])
    window = NSWindow(
      contentRect: NSRect(x: 0, y: 0, width: 600, height: 530), styleMask: [.titled, .closable],
      backing: .buffered, defer: false)
    window.title = "Staggert"
    window.isReleasedWhenClosed = false
    window.delegate = self
    let host = NSHostingView(rootView: Dashboard(store: model))
    host.sizingOptions = []
    window.contentView = host
    window.center()
    if !testingUI { window.setFrameAutosaveName("Staggert") }
    #if DEBUG
      if testingUI {
        model.edit { p in
          for a in model.live.prefix(2) { p.set(a, .first) }
          if let a = model.live.last { p.set(a, .exclude) }
        }
        show()
        if CommandLine.arguments.contains("--render") { render() }
        return
      }
    #endif
    #if PUBLIC_UPDATES
      Updates.shared.start(after: model)
    #endif
    if !model.launchedForRestore { show() }
  }
  #if DEBUG
    func render() {
      let pageCount = 6
      guard previewIndex < 2 * pageCount else {
        NSApp.terminate(nil)
        return
      }
      let n = previewIndex
      window.appearance = NSAppearance(named: n >= pageCount ? .darkAqua : .aqua)
      let host = NSHostingView(rootView: Dashboard(store: model, page: n % pageCount))
      host.sizingOptions = []
      window.contentView = host
      DispatchQueue.main.asyncAfter(deadline: .now() + 0.45) {
        if let rep = host.bitmapImageRepForCachingDisplay(in: host.bounds) {
          host.cacheDisplay(in: host.bounds, to: rep)
          try? rep.representation(using: .png, properties: [:])?.write(
            to: URL(fileURLWithPath: "view-\(n).png"))
        }
        self.previewIndex += 1
        self.render()
      }
    }
  #endif
  func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool
  {
    show()
    return false
  }
  func fitWindow() {
    guard let window, let screen = window.screen ?? NSScreen.main else { return }
    let visible = screen.visibleFrame
    // Twice the former 562-point outer height, including the title bar.
    let height = min(1124, visible.height)
    var frame = window.frame
    guard frame.height != height else { return }
    frame.origin.y = min(
      max(visible.minY, (frame.midY - height / 2).rounded()), visible.maxY - height)
    frame.size.height = height
    window.setFrame(frame, display: true)
  }
  func windowDidChangeScreen(_ notification: Notification) { fitWindow() }
  func applicationDidChangeScreenParameters(_ notification: Notification) { fitWindow() }
  func show() {
    guard window != nil else { return }
    popup.performClose(nil)
    model.refreshLogin()
    model.snapshot()
    fitWindow()
    NSApp.activate(ignoringOtherApps: true)
    window.makeKeyAndOrderFront(nil)
  }
  func windowDidBecomeKey(_ notification: Notification) { model.refreshLogin() }
  @objc func toggle() {
    if NSApp.currentEvent?.type == .rightMouseUp {
      popup.performClose(nil)
      let menu = NSMenu()
      let open = menu.addItem(
        withTitle: "Open Staggert", action: #selector(displayWindow), keyEquivalent: "")
      open.target = self
      #if PUBLIC_UPDATES
        let check = menu.addItem(
          withTitle: "Check for Updates…", action: #selector(checkUpdates), keyEquivalent: "")
        check.target = self
        menu.autoenablesItems = false
        check.isEnabled = Updates.shared.ready
      #endif
      menu.addItem(.separator())
      menu.addItem(
        withTitle: "Quit Staggert", action: #selector(NSApplication.terminate(_:)),
        keyEquivalent: "q")
      if let button = item.button {
        menu.popUp(positioning: nil, at: NSPoint(x: 0, y: button.bounds.height), in: button)
      }
    } else if popup.isShown {
      popup.performClose(nil)
    } else if let button = item.button {
      model.refreshLogin()
      model.snapshot()
      let height = button.window?.screen?.visibleFrame.height ?? 600
      let capacity = max(1, min(7, Int((height - 240) / 44)))
      let view = QuickMenu(store: model, capacity: capacity, openWindow: { [weak self] in self?.show() })
      // AppKit positions the popover before SwiftUI's first layout pass.
      let host = NSHostingController(rootView: view)
      let size = host.view.fittingSize
      popup.contentViewController = host
      popup.contentSize = size
      popup.behavior = .transient
      popup.show(relativeTo: button.bounds, of: button, preferredEdge: .minY)
      popup.contentViewController?.view.window?.makeKey()
    }
  }
  #if PUBLIC_UPDATES
    @objc func checkUpdates() { Updates.shared.check() }
  #endif
  @objc func displayWindow() { show() }
  func applicationWillTerminate(_ notification: Notification) {
    model.shutdown()
    #if DEBUG
      if testingUI { try? FileManager.default.removeItem(at: storage) }
    #endif
  }
}
umask(0o077)
let app = NSApplication.shared
let delegate = Delegate()
app.delegate = delegate
app.setActivationPolicy(.accessory)
app.run()
