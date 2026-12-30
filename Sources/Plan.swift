import Foundation

enum Rule: String, Codable, CaseIterable {
  case first = "First"
  case always = "Always"
  case reopen = "If open"
  case exclude = "Exclude"
  var hint: String {
    switch self {
    case .first: return "Start before the regular queue, even when closed."
    case .always: return "Include at every login, even when closed."
    case .reopen: return "Only reopen if running at the end of your session."
    case .exclude: return "Turn off this source. The other list can still open the app."
    }
  }
}

struct Entry: Identifiable, Codable, Equatable {
  var id: String
  var path: String
  var url: URL { URL(fileURLWithPath: path) }
  var name: String { url.deletingPathExtension().lastPathComponent }
  var eligible: Bool {
    path.hasPrefix("/") && path == url.standardizedFileURL.path && url.pathExtension == "app"
      && !id.isEmpty && !["com.apple.finder", "com.samspring.Staggert"].contains(id)
      && !["/.Trash/", "/.Trashes/", "/AppTranslocation/", ".app/Contents/", "/System/Library/"]
        .contains(where: path.contains)
  }
}

enum Source: String, CaseIterable, Codable {
  case session = "Session Restore"
  case login = "Login Items"
}
struct LoginItem: Codable, Equatable {
  var app: Entry
  var rule: Rule
}

struct Plan: Codable, Equatable {
  // Optional so plans saved before separate login rules still decode.
  var loginItems: [LoginItem]?
  var localLogin: LoginOwnership?
  var rules: [String: Rule] = [:]
  var pinned: [Entry] = []
  var order: [String] = []
  var delay = 12.0
  var interval = 2.5
  var automatic = true

  func rule(_ a: Entry, in source: Source = .session) -> Rule {
    if source == .login { return loginItems?.first(where: { $0.app.id == a.id })?.rule ?? .exclude }
    return rules[a.id] ?? .reopen
  }
  func priority(_ a: Entry) -> Int {
    if rule(a) == .first || rule(a, in: .login) == .first { return 0 }
    if rule(a) == .exclude && rule(a, in: .login) == .exclude { return 2 }
    return 1
  }
  func sources(_ a: Entry, open: Set<String>) -> [Source] {
    if onMac(a) { return [] }
    var result: [Source] = []
    if includes(a, open: open) { result.append(.session) }
    if rule(a, in: .login) != .exclude { result.append(.login) }
    return result
  }
  mutating func configure(_ app: Entry, _ value: Rule, in source: Source) {
    if source == .session {
      set(app, value)
      return
    }
    guard value != .reopen else { return }
    var items = loginItems ?? []
    let entry = LoginItem(app: app, rule: value)
    if let i = items.firstIndex(where: { $0.app.id == app.id }) {
      items[i] = entry
    } else {
      items.append(entry)
    }
    loginItems = items
  }
  mutating func remove(_ app: Entry, from source: Source) {
    if source == .session { forget(app) } else { loginItems?.removeAll { $0.app.id == app.id } }
  }
  func entries(_ live: [Entry], in source: Source) -> [Entry] {
    let sourceApps = source == .session ? live + pinned : (loginItems ?? []).map(\.app)
    let ids = Set(sourceApps.map(\.id))
    return rows(live).filter { ids.contains($0.id) }
  }
  mutating func move(_ a: Entry, by delta: Int, in source: Source, live: [Entry]) {
    let visible = entries(live, in: source)
    guard let i = visible.firstIndex(where: { $0.id == a.id }), visible.indices.contains(i + delta)
    else { return }
    let other = visible[i + delta]
    guard priority(a) == priority(other) else { return }
    var ids = rows(live).map(\.id)
    guard let x = ids.firstIndex(of: a.id), let y = ids.firstIndex(of: other.id) else { return }
    ids.swapAt(x, y)
    order = ids + order.filter { !ids.contains($0) }
  }
  func includes(_ a: Entry, open: Set<String>) -> Bool {
    switch rule(a) {
    case .first, .always: return true
    case .reopen: return automatic && open.contains(a.id)
    case .exclude: return false
    }
  }
  func rows(_ live: [Entry]) -> [Entry] {
    var seen = Set<String>()
    let all = (live + pinned + (loginItems ?? []).map(\.app)).filter {
      $0.eligible && seen.insert($0.id).inserted
    }
    func weight(_ a: Entry) -> Int {
      let group = priority(a)
      return group * (order.count + 1) + (order.firstIndex(of: a.id) ?? order.count)
    }
    return all.sorted { weight($0) < weight($1) }
  }
  func queue(_ live: [Entry]) -> [Entry] {
    let ids = Set(live.map(\.id))
    return rows(live).filter { !sources($0, open: ids).isEmpty }
  }
  mutating func set(_ a: Entry, _ value: Rule) {
    rules[a.id] = value
    pinned.removeAll { $0.id == a.id }
    pinned.append(a)
  }
  mutating func forget(_ a: Entry) {
    rules.removeValue(forKey: a.id)
    pinned.removeAll { $0.id == a.id }
    if loginItems?.contains(where: { $0.app.id == a.id }) != true { order.removeAll { $0 == a.id } }
  }
  func gap(after current: Entry, before next: Entry) -> Double {
    if priority(next) == 0 { return 0.5 }
    return priority(current) == 0 ? delay : interval
  }
}

extension Plan {
  func offsets(for list: [Entry]) -> [String: Double] {
    var result = [String: Double]()
    var time = 0.0
    for i in list.indices {
      if i > 0 { time += gap(after: list[i - 1], before: list[i]) }
      result[list[i].id] = time
    }
    return result
  }
}

struct SettingsBackup: Codable, Equatable {
  let format: String
  let created: Date
  let plan: Plan
  init(_ plan: Plan) {
    self.format = plan.loginItems == nil ? "Staggert-1" : "Staggert-2"
    self.created = Date()
    var portable = plan
    portable.localLogin = nil
    self.plan = portable
  }
  static func load(_ url: URL) throws -> SettingsBackup {
    let attributes = try url.resourceValues(forKeys: [.isRegularFileKey, .fileSizeKey])
    guard attributes.isRegularFile == true, let size = attributes.fileSize, size <= 4_000_000 else {
      throw CocoaError(.fileReadCorruptFile)
    }
    let b = try JSONDecoder().decode(Self.self, from: Data(contentsOf: url))
    let p = b.plan
    let ids = Set(p.pinned.map(\.id))
    let login = p.loginItems ?? []
    guard p.localLogin == nil, b.format == (p.loginItems == nil ? "Staggert-1" : "Staggert-2"),
      login.allSatisfy({ $0.app.eligible && $0.rule != .reopen }),
      Set(login.map { $0.app.id }).count == login.count, (0...60).contains(p.delay),
      (0.5...15).contains(p.interval),
      ids.count == p.pinned.count, ids == Set(p.rules.keys), p.pinned.allSatisfy({ $0.eligible }),
      Set(p.order).count == p.order.count
    else { throw CocoaError(.fileReadCorruptFile) }
    return b
  }
  func export(to url: URL) throws {
    try JSONEncoder().encode(self).write(to: url, options: .atomic)
    guard try Self.load(url) == self else { throw CocoaError(.fileWriteUnknown) }
  }
}

// This Mac only. A backup must never authorize changes to another Mac's startup.
struct LoginOwnership: Codable, Equatable {
  var automatic = false
  var exceptions = [Entry]()
  var handedOff = [Entry]()
  var useMac: Bool { !handedOff.isEmpty }
  var lastImport = [String: Date]()

  func protects(_ app: Entry) -> Bool {
    exceptions.contains { $0.id == app.id || $0.path == app.path }
  }
}

extension Plan {
  var ownership: LoginOwnership {
    get { localLogin ?? LoginOwnership() }
    set { localLogin = newValue }
  }

  func onMac(_ app: Entry) -> Bool {
    ownership.handedOff.contains { $0.id == app.id }
  }

  // Use saved paths, never an arbitrary running copy with the same identifier.
  var fixedLaunches: [Entry] {
    rows([]).filter { app in
      [rule(app), rule(app, in: .login)].contains { $0 == .always || $0 == .first }
    }
  }

  func candidates(_ native: [Entry]) -> [Entry] {
    guard ownership.automatic, !ownership.useMac else { return [] }
    return native.filter { app in
      app.eligible && !ownership.protects(app)
        && (app.path.hasPrefix("/Applications/") || app.path.hasPrefix("/System/Applications/")
          || app.path.hasPrefix(FileManager.default.homeDirectoryForCurrentUser.path + "/Applications/"))
        && rules[app.id] != .exclude
        && !(loginItems ?? []).contains { $0.app.id == app.id && $0.rule == .exclude }
        && !rows([]).contains { $0.id == app.id && $0.path != app.path }
        && native.filter { $0.id == app.id }.count == 1
    }
  }

  // Commit before removing a native entry. An interruption can leave a redundant
  // registration, but must never leave an app with neither launcher.
  mutating func takeOver(_ app: Entry) {
    if !fixedLaunches.contains(app) { configure(app, .always, in: .login) }
    ownership.handedOff.removeAll { $0.id == app.id }
  }
}
