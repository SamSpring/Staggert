import Cocoa
import ServiceManagement
import SwiftUI
import UserNotifications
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
  @Published var busy = false
  @Published var nativeItems = [NativeLogin]()
  @Published var transferInfo = ""
  private let retryMessage = "System Events is busy. Staggert will retry automatically."
  @Published var monitorPaused = false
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
  private lazy var monitor = LoginMonitor(
    maintenance: { [weak self] in
      self?.refreshLogin()
      self?.snapshot()
    },
    check: { [weak self] in self?.checkForNewItems() ?? false })
  var rows: [Entry] { plan.rows(live) }
  var upcoming: [Entry] { plan.queue(live) }
  var needsApproval: Bool { !testingUI && service.status == .requiresApproval }
  func refreshLogin() {
    guard !testingUI else { return }
    let enabled = service.status == .enabled
    if login != enabled { login = enabled }
    updateMonitoring()
  }

  private var canManage: Bool {
    writable && login && plan.ownership.automatic && !locked && !monitorPaused
      && !testingUI && !frozen && !restoring
  }

  private func updateMonitoring(justScanned: Bool = false) {
    guard writable, !testingUI else { return }
    if frozen { monitor.stop(); return }
    monitor.configure(enabled: canManage, busy: busy || restoring, justScanned: justScanned)
  }

  func openedLogin() {
    refreshLogin()
    if canManage { monitor.catchUp(openingLogin: true) }
  }

  func shutdown() {
    pending?.cancel()
    monitor.stop()
  }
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
    guard writable, !busy else { return }
    var p = plan
    change(&p)
    if locked && (p.loginItems != plan.loginItems || p.rules != plan.rules) { return }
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
        snapshot(live)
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
      self?.shutdown()
      DispatchQueue.main.asyncAfter(deadline: .now() + 180) {
        self?.frozen = false
        self?.restoring = false
        self?.schedule()
        self?.refreshLogin()
      }
    }
    for name in [NSWorkspace.didWakeNotification, NSWorkspace.sessionDidBecomeActiveNotification] {
      _ = center.addObserver(forName: name, object: nil, queue: .main) { [weak self] _ in
        guard let self, !self.frozen, !self.restoring else { return }
        self.refreshLogin()
        self.schedule()
        if self.canManage { self.monitor.catchUp() }
      }
    }
    updateMonitoring()
  }
  func schedule() {
    guard writable, !frozen, !restoring else { return }
    pending?.cancel()
    let item = DispatchWorkItem { [weak self] in self?.snapshot() }
    pending = item
    DispatchQueue.main.asyncAfter(deadline: .now() + 8, execute: item)
  }
  func snapshot(_ current: [Entry]? = nil) {
    guard writable, !frozen, !restoring else { return }
    pending?.cancel()
    pending = nil
    let list = current ?? runningApps()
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
    updateMonitoring()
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
    updateMonitoring()
  }
}

extension Store {
  var undoURL: URL { storage.appendingPathComponent("Before Restore.json") }
  func restore(_ backup: SettingsBackup) throws {
    guard writable && !restoring && !busy && !locked else { throw CocoaError(.fileWriteNoPermission) }
    try SettingsBackup(plan).export(to: undoURL)
    var restored = backup.plan
    restored.localLogin = plan.localLogin
    try write(restored, "plan.json")
    plan = restored
    notice = ""
  }
}

enum LoginTask {
  case scan, enable, checkNew, send, bringBack, importOne(Entry), release(Entry)
}

extension Store {
  var locked: Bool { plan.ownership.useMac }
  var pendingHandoff: [Entry] {
    plan.fixedLaunches.filter { !plan.onMac($0) && !plan.ownership.protects($0) }
  }

  private func checkForNewItems() -> Bool {
    guard canManage, !busy else { return false }
    guard service.status == .enabled else { refreshLogin(); return false }
    transfer(.checkNew)
    return true
  }

  private func commitLogin(_ update: (inout Plan) -> Void) throws {
    guard writable, !frozen, !restoring, !testingUI else { throw LoginFailure.unavailable }
    var updated = plan
    update(&updated)
    try write(updated, "plan.json")
    guard try read("plan.json") as Plan? == updated else { throw LoginFailure.save }
    plan = updated
  }

  func setException(_ app: Entry, keep: Bool) {
    guard !busy, !locked else { return }
    do {
      try commitLogin { p in
        p.ownership.exceptions.removeAll { $0.id == app.id || $0.path == app.path }
        if keep { p.ownership.exceptions.append(app) }
      }
      if !keep && canManage { monitor.requestCheck() }
    } catch { transferInfo = error.localizedDescription }
  }

  func stopImporting() {
    guard !busy else { return }
    do {
      try commitLogin { $0.ownership.automatic = false }
      monitorPaused = false
      updateMonitoring()
      transferInfo = "Automatic management of new login items is off."
    } catch { transferInfo = error.localizedDescription }
  }

  func transfer(_ task: LoginTask) {
    guard !busy, !restoring, !frozen, writable, !testingUI else {
      transferInfo = LoginFailure.unavailable.localizedDescription
      return
    }
    let automatic: Bool
    if case .checkNew = task { automatic = true } else { automatic = false }
    guard !automatic || canManage else { return }
    busy = true
    updateMonitoring()
    Task { @MainActor in
      var changed = false
      var retry = false
      var reset = false
      var rescan = false
      defer {
        if automatic { monitor.finish(changed: changed, retry: retry) }
        busy = false
        updateMonitoring(justScanned: reset)
        if rescan && canManage { monitor.requestCheck(delay: 12) }
      }
      var current = ""
      var skipped = [String]()
      defer {
        if !skipped.isEmpty {
          transferInfo += " Check macOS Login Items for " + skipped.joined(separator: ", ") + "."
        }
      }
      do {
        if case .release(let app) = task {
          guard plan.onMac(app), service.status == .enabled else { throw LoginFailure.disabled }
          try commitLogin { $0.ownership.handedOff.removeAll { $0.id == app.id } }
          transferInfo = "Restored the rule for " + app.name + ". Check macOS for duplicate entries."
          return
        }
        let items = try await LoginReader.shared.read(automatic: automatic)
        guard !frozen, !restoring else { throw LoginFailure.unavailable }
        if automatic && (!canManage || service.status != .enabled) { refreshLogin(); return }
        changed = items != nativeItems
        if changed { nativeItems = items }
        reset = monitorPaused
        monitorPaused = false
        if transferInfo == retryMessage { transferInfo = "" }
        switch task {
        case .release: return
        case .scan:
          transferInfo = "System Events reported \(nativeItems.count) login items."
          rescan = canManage && !plan.candidates(nativeItems.compactMap(\.app)).isEmpty
        case .enable:
          guard !locked, service.status == .enabled else { throw LoginFailure.disabled }
          try commitLogin { p in
            for app in nativeItems.compactMap(\.app) where !p.ownership.protects(app) {
              p.ownership.exceptions.append(app)
            }
            p.ownership.automatic = true
          }
          reset = true
          Task { _ = try? await UNUserNotificationCenter.current().requestAuthorization(options: [.alert]) }
          transferInfo = "Watching for new apps. Existing Mac items stay where they are."
        case .send:
          let apps = pendingHandoff
          guard !apps.isEmpty else { throw LoginFailure.conflict }
          if !locked {
            try SettingsBackup(plan).export(to: storage.appendingPathComponent("Before Handoff.json"))
          }
          for app in apps {
            current = app.name
            do { try await giveToMac(app) }
            catch LoginFailure.conflict {
              skipped.append(app.name)
              nativeItems = try await LoginReader.shared.read(automatic: false)
            }
          }
          let count = plan.ownership.handedOff.count
          transferInfo = count == 1 ? "macOS now opens one app." : "macOS now opens \(count) apps."
        case .bringBack, .importOne, .checkNew:
          let apps: [Entry]
          switch task {
          case .bringBack: apps = plan.ownership.handedOff
          case .importOne(let app): apps = locked ? [] : [app]
          default: apps = plan.candidates(nativeItems.compactMap(\.app))
          }
          guard !apps.isEmpty else { return }
          for app in apps {
            current = app.name
            if automatic {
              guard canManage, service.status == .enabled else { refreshLogin(); return }
              guard let item = uniqueItem(app), item.isUnique(in: nativeItems) else {
                transferInfo = "Left \(app.name) in macOS. Check for duplicate login items."
                continue
              }
            }
            if case .checkNew = task, let last = plan.ownership.lastImport[app.id],
              Date().timeIntervalSince(last) < 3600 {
              try commitLogin { $0.ownership.exceptions.append(app) }
              transferInfo = app.name + " registered again. Added to Exceptions to avoid repeated transfers."
              notifyTransfer(transferInfo)
              continue
            }
            do { try await receive(app, returning: plan.onMac(app)) }
            catch LoginFailure.conflict {
              guard case .bringBack = task else { throw LoginFailure.conflict }
              skipped.append(app.name)
              nativeItems = try await LoginReader.shared.read(automatic: false)
              continue
            }
            if case .checkNew = task { notifyTransfer("Moved " + app.name + " to Staggert.") }
          }
          if case .checkNew = task { return }
          let names = apps.count == 1 && skipped.isEmpty ? apps[0].name : "\(apps.count - skipped.count) apps"
          transferInfo = "Moved \(names) to Staggert."
        }
      } catch {
        if automatic, case LoginFailure.temporary = error {
          retry = true
          transferInfo = retryMessage
          return
        }
        transferInfo = (current.isEmpty ? "" : current + " · ") + error.localizedDescription
        if case .checkNew = task {
          monitorPaused = true
          notifyTransfer("Automatic management paused. Check Login in Staggert.")
        }
      }
    }
  }

  @MainActor private func giveToMac(_ app: Entry) async throws {
    let candidate = NativeLogin(name: app.name, path: app.path, hidden: false)
    guard !frozen, !restoring, candidate.app == app, pendingHandoff.contains(app) else {
      throw LoginFailure.conflict
    }
    if !nativeItems.contains(where: { $0.path == app.path }) {
      guard !nativeItems.contains(where: { $0.app?.id == app.id }) else { throw LoginFailure.conflict }
      nativeItems = try await LoginBridge.run("add", app.path)
    }
    guard uniqueItem(app) != nil else { throw LoginFailure.conflict }
    try commitLogin { p in
      p.ownership.handedOff.append(app)
    }
  }

  private func uniqueItem(_ app: Entry) -> NativeLogin? {
    let matches = nativeItems.filter { $0.path == app.path || $0.app?.id == app.id }
    guard matches.count == 1, matches.first?.app == app else { return nil }
    return matches.first
  }

  @MainActor private func receive(_ app: Entry, returning: Bool) async throws {
    guard service.status == .enabled else { throw LoginFailure.disabled }
    if returning && !nativeItems.contains(where: { $0.path == app.path || $0.app?.id == app.id }) {
      try commitLogin { $0.ownership.handedOff.removeAll { $0.id == app.id } }
      return
    }
    guard !plan.ownership.protects(app),
      !plan.rows([]).contains(where: { $0.id == app.id && $0.path != app.path }),
      let item = uniqueItem(app), item.isUnique(in: nativeItems) else { throw LoginFailure.conflict }
    let previous = plan
    var updated = previous
    updated.takeOver(app)
    updated.ownership.lastImport[app.id] = Date()
    guard updated.queue([]).contains(app) else { throw LoginFailure.save }
    try commitLogin { $0 = updated }
    do {
      guard service.status == .enabled else { throw LoginFailure.disabled }
      nativeItems = try await LoginBridge.run("remove", app.path, item.name)
      guard !nativeItems.contains(where: { $0.path == app.path }) else { throw LoginFailure.conflict }
      transferInfo = "Moved " + app.name + " to Staggert."
    } catch {
      // Roll back only if the original registration is confirmed to still exist.
      if let fresh = try? await LoginReader.shared.read(automatic: true) {
        nativeItems = fresh
        if uniqueItem(app) == item { try commitLogin { $0 = previous } }
      }
      throw error
    }
  }
}
