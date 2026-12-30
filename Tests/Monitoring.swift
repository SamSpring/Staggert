import Cocoa

// No Apple event leaves this test. All login items and replies are synthetic.
@main struct MonitoringTests {
  static func main() throws {
    var quiet = LoginSchedule()
    quiet.manualRead(at: 0)
    precondition(quiet.interval == 1800 && quiet.deadline == nil)
    precondition(!quiet.stale(at: 299, after: 300) && quiet.stale(at: 300, after: 300))
    precondition(!quiet.stale(at: 1799) && quiet.stale(at: 1800))
    quiet.request(at: 1800)
    precondition(quiet.begin(at: 1800) != nil)
    precondition(quiet.deadline == nil)

    var burst = LoginSchedule()
    for _ in 1...100 { burst.signal(at: 3) }
    burst.request(at: 5) // a maintenance tick must not race the new registration
    precondition(burst.begin(at: 14) == nil && burst.deadline == 15)
    precondition(burst.begin(at: 15) == .change && burst.begin(at: 15) == nil)
    burst.signal(at: 16) // signal while the first check is still busy
    burst.completed(.change, changed: true, at: 17)
    precondition(burst.deadline == 75 && burst.begin(at: 75) == .change)
    precondition(burst.deadline == nil)

    var long = LoginSchedule()
    for t in 1...18 { long.signal(at: Double(t)) }
    precondition(long.deadline == 19 && long.begin(at: 19) == .change)
    precondition(long.deadline == 79 && long.begin(at: 79) == .change)
    precondition(long.deadline == nil)

    var noise = LoginSchedule()
    for start in [0.0, 1200.0] {
      for i in 0...2 {
        let t = start + Double(i * 60)
        noise.signal(at: t)
        precondition(noise.begin(at: t + 12) == .change)
        noise.completed(.change, changed: false, at: t + 12)
      }
      precondition(noise.interval == 900 && noise.fallback)
      noise.request(at: start + 1040)
      precondition(noise.begin(at: start + 1040) == .backup)
      noise.completed(.backup, changed: false, at: start + 1041)
      precondition(noise.fallback == (start > 0))
    }

    var missed = LoginSchedule()
    missed.request(at: 0, delay: 12)
    precondition(missed.begin(at: 12) == .startup)
    missed.completed(.startup, changed: true, at: 13)
    precondition(!missed.fallback)
    missed.request(at: 1812)
    precondition(missed.begin(at: 1812) == .backup)
    missed.completed(.backup, changed: true, at: 1813)
    precondition(missed.fallback)

    var retry = LoginSchedule()
    retry.failed(at: 0)
    precondition(retry.begin(at: 60) == .retry)
    retry.failed(at: 60)
    retry.signal(at: 65)
    precondition(retry.deadline == 360 && retry.begin(at: 360) != nil)
    retry.failed(at: 360)
    precondition(retry.deadline == nil)
    let app = NativeLogin(name: "Notes", path: "/Applications/Notes.app", hidden: false)
    let hidden = NativeLogin(name: "notes", path: "/tmp/Different.app", hidden: true)
    let samePath = NativeLogin(name: "Different", path: app.path, hidden: false)
    precondition(app.isUnique(in: [app]))
    precondition(!app.isUnique(in: [app, hidden]))
    precondition(!app.isUnique(in: [app, samePath]))
    precondition(!app.isUnique(in: [app, app]) && !app.isUnique(in: []))
    var deferred = LoginSchedule()
    deferred.request(at: 0, delay: 12)
    deferred.signal(at: 10)
    precondition(deferred.begin(at: 12) == nil && deferred.begin(at: 22) == .change)
    deferred.request(at: 23)
    precondition(deferred.deadline == 82)
    print("Timing, burst, overlap, delayed visibility, fallback and retry tests passed")
    try replies()
  }

  static func replies() throws {
    typealias D = NSAppleEventDescriptor
    func code(_ key: String) -> UInt32 { key.utf8.reduce(0) { ($0 << 8) | UInt32($1) } }
    let request = try LoginReader.request()
    precondition(request.eventID == code("getd"))
    let blockPrompt = UInt(kAEDoNotPromptForUserConsent)
    precondition(LoginReader.options(automatic: true).rawValue & blockPrompt != 0)
    precondition(LoginReader.options(automatic: false).rawValue & blockPrompt == 0)
    func reply(_ rows: [D]) -> D {
      let event = D(eventClass: code("aevt"), eventID: code("ansr"),
        targetDescriptor: .null(), returnID: -1, transactionID: 0)
      let list = D.list()
      for row in rows { list.insert(row, at: 0) }
      event.setParam(list, forKeyword: code("----"))
      return event
    }
    let row = D.record()
    row.setDescriptor(D(string: "Sample"), forKeyword: code("pnam"))
    row.setDescriptor(D(string: "/Applications/Sample.app"), forKeyword: code("ppth"))
    row.setDescriptor(D(boolean: true), forKeyword: code("hidn"))
    let empty = try LoginReader.decode(reply([]))
    let full = try LoginReader.decode(reply(Array(repeating: row, count: 100)))
    precondition(empty.isEmpty && full.count == 100 && full.allSatisfy { $0.hidden && $0.app == nil })
    let partial = D.record()
    partial.setDescriptor(D(string: "Incomplete"), forKeyword: code("pnam"))
    precondition((try? LoginReader.decode(reply([row, partial]))) == nil)
    let denied = reply([])
    denied.setParam(D(int32: Int32(errAEEventNotPermitted)), forKeyword: code("errn"))
    precondition((try? LoginReader.decode(denied)) == nil)
    print("One-request reads, hidden rows, malformed and denied replies passed")
  }
}
