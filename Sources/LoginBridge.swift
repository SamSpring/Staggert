import Foundation
import UserNotifications

struct NativeLogin: Codable, Equatable {
  let name: String
  let path: String
  let hidden: Bool

  // The transfer script addresses items by name. Include hidden rows when
  // checking for collisions so an ambiguous row never starts a transfer.
  func isUnique(in items: [NativeLogin]) -> Bool {
    !name.isEmpty && items.filter {
      $0.path == path || $0.name.caseInsensitiveCompare(name) == .orderedSame
    } == [self]
  }

  var app: Entry? {
    let url = URL(fileURLWithPath: path)
    guard !hidden, path.hasPrefix("/"), path == url.standardizedFileURL.path,
      url.pathExtension == "app", !path.contains(".app/Contents/"),
      url.resolvingSymlinksInPath().path == path,
      let bundle = Bundle(url: url), let id = bundle.bundleIdentifier,
      bundle.executableURL != nil, bundle.object(forInfoDictionaryKey: "LSBackgroundOnly") as? Bool != true
    else { return nil }
    let entry = Entry(id: id, path: path)
    return entry.eligible ? entry : nil
  }
}

enum LoginFailure: LocalizedError {
  case access, conflict, save, disabled, unavailable, incomplete, temporary
  var errorDescription: String? {
    switch self {
    case .incomplete: return "Couldn’t verify the full list. Review macOS Login Items and scan again."
    case .temporary: return "System Events didn’t respond. Try scanning again shortly."
    case .access: return "Check System Events access in Privacy & Security → Automation, then retry."
    case .conflict: return "The login item changed or could not be verified. Review macOS Login Items."
    case .save: return "Couldn’t verify your saved plan. Check available storage."
    case .disabled: return "Turn on Start at login before moving apps to Staggert."
    case .unavailable: return "Transfers are unavailable during preview, logout or a restore."
    }
  }
}

// System Events' Login Items dictionary only. No UI scripting, background
// service changes, shell interpolation, or access to the login database.
struct LoginBridge {
  static let script = #"""
  function run(argv) {
    const events = Application("com.apple.systemevents");
    const items = events.loginItems;
    function snapshot() {
      return items().map(function (item) {
        return {name:item.name(),path:item.path() || "",hidden:item.hidden() !== false};
      });
    }
    const before = snapshot();
    const path = argv[1], name = argv[2];
    const matches = before.filter(function (i) { return i.path === path; });
    if (argv[0] === "add" && matches.length === 0) {
      items.push(events.LoginItem({path:path,hidden:false}));
    } else if (argv[0] === "remove" && matches.length === 1 && !matches[0].hidden &&
               matches[0].name === name && name.length &&
               before.filter(function (i) { return i.name.toLowerCase() === name.toLowerCase(); }).length === 1) {
      const target = items.byName(name);
      if (target.path() !== path || target.hidden() !== false) throw Error("Changed item");
      events.delete(target);
    } else { throw Error("Changed item"); }
    return JSON.stringify(snapshot());
  }
  """#

  static func run(_ action: String, _ path: String, _ name: String = "") async throws -> [NativeLogin] {
    try await Task.detached(priority: .utility) {
      let task = Process()
      task.executableURL = URL(fileURLWithPath: "/usr/bin/osascript")
      task.arguments = ["-l", "JavaScript", "-e", script, "--", action, path, name]
      let output = Pipe()
      task.standardOutput = output
      task.standardError = FileHandle.nullDevice
      try task.run()
      let deadline = DispatchWorkItem { if task.isRunning { task.terminate() } }
      DispatchQueue.global().asyncAfter(deadline: .now() + 90, execute: deadline)
      defer { deadline.cancel() }
      let data = output.fileHandleForReading.readDataToEndOfFile()
      task.waitUntilExit()
      guard task.terminationStatus == 0,
        let result = try? JSONDecoder().decode([NativeLogin].self, from: data)
      else { throw LoginFailure.conflict }
      return result
    }.value
  }
}

func notifyTransfer(_ text: String) {
  let center = UNUserNotificationCenter.current()
  center.getNotificationSettings { settings in
    guard settings.authorizationStatus == .authorized else { return }
    let body = UNMutableNotificationContent()
    body.title = "Staggert"
    body.body = text
    center.add(UNNotificationRequest(identifier: UUID().uuidString, content: body, trigger: nil))
  }
}
