import Cocoa
import SwiftUI

final class Delegate: NSObject, NSApplicationDelegate, NSWindowDelegate {
  let model = Store()
  var item: NSStatusItem!
  var window: NSWindow!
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
    window.contentView = NSHostingView(rootView: Dashboard(store: model))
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
    if !model.launchedForRestore { show() }
  }
  #if DEBUG
    func render() {
      guard previewIndex < 10 else {
        NSApp.terminate(nil)
        return
      }
      let n = previewIndex
      window.appearance = NSAppearance(named: n >= 5 ? .darkAqua : .aqua)
      let host = NSHostingView(rootView: Dashboard(store: model, page: n % 5))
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
  func show() {
    guard window != nil else { return }
    model.refreshLogin()
    model.snapshot()
    NSApp.activate(ignoringOtherApps: true)
    window.makeKeyAndOrderFront(nil)
  }
  func windowDidBecomeKey(_ notification: Notification) { model.refreshLogin() }
  @objc func toggle() {
    if NSApp.currentEvent?.type == .rightMouseUp {
      let menu = NSMenu()
      let open = menu.addItem(
        withTitle: "Open Staggert", action: #selector(displayWindow), keyEquivalent: "")
      open.target = self
      menu.addItem(.separator())
      menu.addItem(
        withTitle: "Quit Staggert", action: #selector(NSApplication.terminate(_:)),
        keyEquivalent: "q")
      if let button = item.button {
        menu.popUp(positioning: nil, at: NSPoint(x: 0, y: button.bounds.height), in: button)
      }
    } else if window.isKeyWindow {
      window.close()
    } else {
      show()
    }
  }
  @objc func displayWindow() { show() }
  func applicationWillTerminate(_ notification: Notification) {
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
