import Foundation

func entry(_ name: String) -> Entry {
  Entry(id: "test." + name, path: "/Applications/" + name + ".app")
}
let a = entry("Amber")
let b = entry("Blue")
let c = entry("Coral")
let d = entry("Dawn")
var p = Plan()
let live = [b, c, b]
assert(p.queue(live) == [b, c])
p.set(a, .first)
p.set(c, .exclude)
p.set(d, .always)
assert(p.queue(live) == [a, b, d])
assert(p.gap(after: a, before: b) == 12 && p.gap(after: b, before: d) == 2.5)
p.order = [d.id, b.id]
assert(p.queue(live) == [a, d, b])
p.set(d, .first)
assert(p.queue(live) == [d, a, b])
assert(p.gap(after: d, before: a) == 0.5)
p.automatic = false
assert(p.queue(live) == [d, a])
p.automatic = true
p.forget(d)
assert(p.queue(live) == [a, b])
p.set(c, .reopen)
assert(p.queue([]) == [a])
assert(p.queue(live) == [a, b, c])
assert(!Entry(id: "com.apple.finder", path: "/Applications/Finder.app").eligible)
assert(!Entry(id: "test", path: "/Applications/Sample.app/Contents/Helper.app").eligible)
assert(!Entry(id: "test", path: "/tmp/.Trash/Sample.app").eligible)
assert(!Entry(id: "com.samspring.Staggert", path: "/Applications/Staggert.app").eligible)
let saved = try JSONEncoder().encode(p)
let restored = try JSONDecoder().decode(Plan.self, from: saved)
assert(restored == p)
print("Plan tests passed")

let schedule = p.offsets(for: p.queue(live))
assert(schedule == [a.id: 0, b.id: 12, c.id: 14.5])
let temporary = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
try FileManager.default.createDirectory(at: temporary, withIntermediateDirectories: true)
defer { try? FileManager.default.removeItem(at: temporary) }
let url = temporary.appendingPathComponent("backup.json")
let backup = SettingsBackup(p)
try backup.export(to: url)
let decoded = try SettingsBackup.load(url)
assert(decoded == backup)
var bad = p
bad.interval = -1
try JSONEncoder().encode(SettingsBackup(bad)).write(to: url)
assert((try? SettingsBackup.load(url)) == nil)
try Data("invalid".utf8).write(to: url)
assert((try? SettingsBackup.load(url)) == nil)
print("Timing and backup tests passed")
