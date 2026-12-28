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
    case .exclude: return "Never open through Staggert."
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

struct Plan: Codable, Equatable {
  var rules: [String: Rule] = [:]
  var pinned: [Entry] = []
  var order: [String] = []
  var delay = 12.0
  var interval = 2.5
  var automatic = true

  func rule(_ a: Entry) -> Rule { rules[a.id] ?? .reopen }
  func includes(_ a: Entry, open: Set<String>) -> Bool {
    switch rule(a) {
    case .first, .always: return true
    case .reopen: return automatic && open.contains(a.id)
    case .exclude: return false
    }
  }
  func rows(_ live: [Entry]) -> [Entry] {
    var seen = Set<String>()
    let all = (live + pinned).filter { $0.eligible && seen.insert($0.id).inserted }
    func weight(_ a: Entry) -> Int {
      let group = rule(a) == .first ? 0 : (rule(a) == .exclude ? 2 : 1)
      return group * (order.count + 1) + (order.firstIndex(of: a.id) ?? order.count)
    }
    return all.sorted { weight($0) < weight($1) }
  }
  func queue(_ live: [Entry]) -> [Entry] {
    let ids = Set(live.map(\.id))
    return rows(live).filter { includes($0, open: ids) }
  }
  mutating func set(_ a: Entry, _ value: Rule) {
    rules[a.id] = value
    pinned.removeAll { $0.id == a.id }
    pinned.append(a)
  }
  mutating func forget(_ a: Entry) {
    rules.removeValue(forKey: a.id)
    pinned.removeAll { $0.id == a.id }
    order.removeAll { $0 == a.id }
  }
  func gap(after current: Entry, before next: Entry) -> Double {
    if rule(next) == .first { return 0.5 }
    return rule(current) == .first ? delay : interval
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
    self.format = "Staggert-1"
    self.created = Date()
    self.plan = plan
  }
  static func load(_ url: URL) throws -> SettingsBackup {
    let attributes = try url.resourceValues(forKeys: [.isRegularFileKey, .fileSizeKey])
    guard attributes.isRegularFile == true, let size = attributes.fileSize, size <= 4_000_000 else {
      throw CocoaError(.fileReadCorruptFile)
    }
    let b = try JSONDecoder().decode(Self.self, from: Data(contentsOf: url))
    let p = b.plan
    let ids = Set(p.pinned.map(\.id))
    guard b.format == "Staggert-1", (0...60).contains(p.delay), (0.5...15).contains(p.interval),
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
