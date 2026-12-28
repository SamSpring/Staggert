import Cocoa
import ServiceManagement
import SwiftUI
import UniformTypeIdentifiers

struct Snapshot: Codable {
  var login: String
  var apps: [Entry]
}
let workspace = NSWorkspace.shared
let fileManager = FileManager.default
let sessionInfo = CGSessionCopyCurrentDictionary() as? [String: Any] ?? [:]
let sessionID = sessionInfo["CGSSessionUniqueSessionUUID"] as? String ?? ""
let directory = fileManager.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
  .appendingPathComponent("Staggert")
#if DEBUG
  let testingUI = CommandLine.arguments.contains("--preview")
#else
  let testingUI = false
#endif
let storage =
  testingUI ? fileManager.temporaryDirectory.appendingPathComponent(UUID().uuidString) : directory

func runningApps() -> [Entry] {
  var seen = Set<String>()
  return workspace.runningApplications.compactMap { a in
    guard a.activationPolicy == .regular, !a.isTerminated,
      let id = a.bundleIdentifier, let url = a.bundleURL
    else { return nil }
    var entry = Entry(id: id, path: url.standardizedFileURL.path)
    if entry.path.contains("/Library/Application Support/") {
      let stable = URL(fileURLWithPath: "/Applications").appendingPathComponent(
        url.lastPathComponent)
      if Bundle(url: stable)?.bundleIdentifier == id { entry.path = stable.path }
    }
    return entry.eligible && seen.insert(id).inserted ? entry : nil
  }
}

final class Store: ObservableObject {
  @Published var plan = Plan()
  @Published var live = [Entry]()
  @Published var login = false
  @Published var notice = ""
  @Published var activity = [String]()
  @Published var restoring = false
  private(set) var launchedForRestore = false
  private var queue = [Entry]()
  private var previousOpen = Set<String>()
  private var observed = Set<String>()
  private var frozen = false
  private var pending: DispatchWorkItem?
  private var saved: [Entry]?
  private var writable = false
  private let service = SMAppService.mainApp
  var rows: [Entry] { plan.rows(live) }
  var upcoming: [Entry] { plan.queue(live) }
  var needsApproval: Bool { !testingUI && service.status == .requiresApproval }
  func refreshLogin() { if !testingUI { login = service.status == .enabled } }
  func toggleLogin(_ on: Bool) {
    if testingUI {
      login = on
      return
    }
    do {
      if on { try service.register() } else { try service.unregister() }
      notice = ""
    } catch { notice = "Check Staggert in System Settings → Login Items." }
    refreshLogin()
  }
  func write<T: Encodable>(_ value: T, _ name: String) throws {
    try JSONEncoder().encode(value).write(
      to: storage.appendingPathComponent(name), options: .atomic)
  }
  func read<T: Decodable>(_ name: String) throws -> T? {
    let url = storage.appendingPathComponent(name)
    guard fileManager.fileExists(atPath: url.path) else { return nil }
    return try JSONDecoder().decode(T.self, from: Data(contentsOf: url))
  }
  func edit(_ change: (inout Plan) -> Void) {
    guard writable else { return }
    var p = plan
    change(&p)
    do {
      try write(p, "plan.json")
      plan = p
      notice = ""
    } catch { notice = "Save failed. Check available disk space." }
  }
  @discardableResult func add(to source: Source) -> Bool {
    let panel = NSOpenPanel()
    panel.allowedContentTypes = [.applicationBundle]
    panel.allowsMultipleSelection = true
    panel.directoryURL = URL(fileURLWithPath: "/Applications")
    panel.prompt = "Add"
    guard panel.runModal() == .OK else { return false }
    for url in panel.urls {
      let e = Entry(
        id: Bundle(url: url)?.bundleIdentifier ?? "", path: url.standardizedFileURL.path)
      if e.eligible {
        edit { $0.configure(e, source == .session ? .reopen : .always, in: source) }
      } else {
        notice = "Choose a standalone app other than Finder or Staggert."
      }
    }
    return true
  }
  func start() {
    do {
      try fileManager.createDirectory(
        at: storage, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
      plan = try read("plan.json") ?? Plan()
      guard (0...60).contains(plan.delay), (0.5...15).contains(plan.interval) else {
        throw CocoaError(.fileReadCorruptFile)
      }
      activity = (try? read("activity.json")) ?? []
      let previous: Snapshot? = try read("session.json")
      live = runningApps()
      refreshLogin()
      guard !sessionID.isEmpty else { throw CocoaError(.fileReadUnknown) }
      writable = true
      if testingUI { login = true }
      if let previous, previous.login != sessionID, login, !testingUI,
        sessionInfo["kCGSSessionLoginwindowSafeLogin"] as? Bool != true,
        sessionInfo["kCGSSessionSystemSafeBoot"] as? Bool != true
      {
        try write(Snapshot(login: sessionID, apps: previous.apps), "session.json")
        launchedForRestore = true
        previousOpen = Set(previous.apps.map(\.id))
        queue = plan.queue(previous.apps)
        observed = Set(workspace.runningApplications.compactMap(\.bundleIdentifier))
        restoring = true
        activity = []
        record("Login · " + Date().formatted(date: .abbreviated, time: .shortened))
        advance()
      } else {
        snapshot()
      }
    } catch {
      writable = false
      notice = "Couldn’t read local settings. Check the Staggert folder."
    }
    let center = workspace.notificationCenter
    for name in [
      NSWorkspace.didLaunchApplicationNotification, NSWorkspace.didTerminateApplicationNotification,
    ] {
      _ = center.addObserver(forName: name, object: nil, queue: .main) { [weak self] n in
        guard let self,
          let app = n.userInfo?[NSWorkspace.applicationUserInfoKey] as? NSRunningApplication
        else { return }
        if self.restoring, name == NSWorkspace.didLaunchApplicationNotification,
          let id = app.bundleIdentifier
        {
          self.observed.insert(id)
        }
        if app.activationPolicy == .regular
          || self.live.contains(where: { $0.id == app.bundleIdentifier })
        {
          self.schedule()
        }
      }
    }
    _ = center.addObserver(forName: NSWorkspace.willPowerOffNotification, object: nil, queue: .main)
    { [weak self] _ in
      self?.frozen = true
      self?.pending?.cancel()
      DispatchQueue.main.asyncAfter(deadline: .now() + 180) {
        self?.frozen = false
        self?.restoring = false
        self?.schedule()
      }
    }
    let timer = Timer.scheduledTimer(withTimeInterval: 60, repeats: true) { [weak self] _ in
      self?.schedule()
    }
    timer.tolerance = 6
  }
  func schedule() {
    pending?.cancel()
    let item = DispatchWorkItem { [weak self] in self?.snapshot() }
    pending = item
    DispatchQueue.main.asyncAfter(deadline: .now() + 8, execute: item)
  }
  func snapshot() {
    guard writable, !frozen, !restoring else { return }
    let list = runningApps()
    if list != live { live = list }
    guard list != saved else { return }
    do {
      try write(Snapshot(login: sessionID, apps: list), "session.json")
      saved = list
    } catch { notice = "Couldn’t save the app list. Check available disk space." }
  }
  func record(_ text: String) {
    activity.append(text)
    try? write(activity, "activity.json")
  }
  func stop() {
    queue = []
    restoring = false
    record("Stopped by you")
    schedule()
  }
  private func advance() {
    guard restoring, !frozen else { return }
    while !queue.isEmpty {
      let app = queue.removeFirst()
      let reasons = plan.sources(app, open: previousOpen)
      if reasons.isEmpty {
        record("Excluded · " + app.name)
        continue
      }
      let detail = app.name + " · " + reasons.map(\.rawValue).joined(separator: " + ")
      if observed.contains(app.id)
        || !NSRunningApplication.runningApplications(withBundleIdentifier: app.id).isEmpty
      {
        record("Already running · " + detail)
      } else if Bundle(url: app.url)?.bundleIdentifier != app.id {
        record("Missing or changed · " + detail)
      } else {
        observed.insert(app.id)
        let options = NSWorkspace.OpenConfiguration()
        options.activates = false
        options.createsNewApplicationInstance = false
        options.promptsUserIfNeeded = false
        workspace.openApplication(at: app.url, configuration: options) { [weak self] proc, _ in
          DispatchQueue.main.async {
            self?.record((proc == nil ? "Failed · " : "Opened · ") + detail)
          }
        }
      }
      if let next = queue.first {
        let wait = plan.gap(after: app, before: next)
        DispatchQueue.main.asyncAfter(deadline: .now() + wait) { [weak self] in self?.advance() }
        return
      }
    }
    restoring = false
    schedule()
  }
}

extension Store {
  var undoURL: URL { storage.appendingPathComponent("Before Restore.json") }
  func restore(_ backup: SettingsBackup) throws {
    guard writable && !restoring else { throw CocoaError(.fileWriteNoPermission) }
    try SettingsBackup(plan).export(to: undoURL)
    try write(backup.plan, "plan.json")
    plan = backup.plan
    notice = ""
  }
}
