import CoreServices
import Foundation

// Elapsed seconds on a continuous clock, including sleep. This state never
// persists across logins. Signals carry no app names or launch instructions.
struct LoginSchedule {
  enum Reason { case startup, change, backup, retry }
  private var firstSignal: TimeInterval?
  private var lastSignal: TimeInterval?
  private var requested: TimeInterval?
  private var lastCheck: TimeInterval?
  private var lastManualRead: TimeInterval?
  private var retryAfter: TimeInterval?
  private var failures = 0
  private var unchanged = [TimeInterval]()
  private var retriedWatcher = false
  private(set) var fallback = false

  var interval: TimeInterval { fallback ? 900 : 1800 }
  var deadline: TimeInterval? {
    let due: TimeInterval
    if let firstSignal, let lastSignal {
      due = min(lastSignal + 12, firstSignal + 18)
    } else if let requested {
      due = requested
    } else { return nil }
    return max(due, (lastCheck ?? -.infinity) + 60, retryAfter ?? -.infinity)
  }

  mutating func signal(at now: TimeInterval) {
    firstSignal = firstSignal ?? now
    lastSignal = now
  }

  mutating func request(at now: TimeInterval, delay: TimeInterval = 0) {
    requested = min(requested ?? .infinity, now + delay)
  }

  func stale(at now: TimeInterval, after age: TimeInterval? = nil) -> Bool {
    let last = max(lastCheck ?? -.infinity, lastManualRead ?? -.infinity)
    return requested == nil && now - last >= (age ?? interval)
  }

  mutating func manualRead(at now: TimeInterval) { lastManualRead = now }

  // Consume only the triggering burst. A later event, including one that
  // arrives during a read, must still be checked after it settles.
  mutating func begin(at now: TimeInterval) -> Reason? {
    guard let deadline, now >= deadline else { return nil }
    let reason: Reason = lastSignal != nil ? .change :
      retryAfter != nil ? .retry : lastCheck == nil ? .startup : .backup
    requested = nil
    retryAfter = nil
    lastCheck = now
    if let lastSignal, now < lastSignal + 12 {
      firstSignal = lastSignal
    } else {
      firstSignal = nil
      lastSignal = nil
    }
    return reason
  }

  mutating func failed(at now: TimeInterval) {
    failures += 1
    guard failures <= 2 else { return } // Then wait for the next normal check.
    let delay: TimeInterval = failures == 1 ? 60 : 300
    retryAfter = now + delay
    request(at: now, delay: delay)
  }

  mutating func suspendWatcher() {
    fallback = true
    unchanged.removeAll()
  }

  mutating func completed(_ reason: Reason, changed: Bool, at now: TimeInterval) {
    failures = 0
    if fallback {
      if reason == .backup && !retriedWatcher {
        retriedWatcher = true
        fallback = false
      }
      return
    }
    if changed {
      unchanged.removeAll()
      if reason == .backup && firstSignal == nil { suspendWatcher() }
    } else if reason == .change {
      unchanged.removeAll { now - $0 > 600 }
      unchanged.append(now)
      if unchanged.count >= 3 { suspendWatcher() }
    }
  }
}

// Observe only a change to the directory. Its location is an implementation
// detail of macOS. Never open a database or rely on the stream for correctness.
final class LoginSignal {
  static let directory = "/private/var/db/com.apple.backgroundtaskmanagement"
  private var stream: FSEventStreamRef?
  private let receive: (Bool) -> Void

  init(_ receive: @escaping (Bool) -> Void) { self.receive = receive }

  func start(path: String = LoginSignal.directory) -> Bool {
    guard stream == nil else { return true }
    var context = FSEventStreamContext(
      version: 0, info: Unmanaged.passUnretained(self).toOpaque(),
      retain: nil, release: nil, copyDescription: nil)
    guard let source = FSEventStreamCreate(nil, { source, info, count, _, flags, _ in
      guard let info else { return }
      let observer = Unmanaged<LoginSignal>.fromOpaque(info).takeUnretainedValue()
      guard observer.stream == source else { return }
      let lost = FSEventStreamEventFlags(
        kFSEventStreamEventFlagMustScanSubDirs | kFSEventStreamEventFlagUserDropped |
        kFSEventStreamEventFlagKernelDropped | kFSEventStreamEventFlagEventIdsWrapped |
        kFSEventStreamEventFlagRootChanged | kFSEventStreamEventFlagUnmount)
      observer.receive((0..<count).contains { flags[$0] & lost != 0 })
    }, &context, [path] as CFArray, FSEventStreamEventId(kFSEventStreamEventIdSinceNow),
      1, FSEventStreamCreateFlags(kFSEventStreamCreateFlagWatchRoot)) else { return false }
    FSEventStreamSetDispatchQueue(source, .main)
    guard FSEventStreamStart(source) else {
      FSEventStreamInvalidate(source)
      FSEventStreamRelease(source)
      return false
    }
    stream = source
    return true
  }

  // The stream, callbacks and its owner all live on the main queue.
  func stop() {
    guard let source = stream else { return }
    stream = nil
    FSEventStreamStop(source)
    FSEventStreamInvalidate(source)
    FSEventStreamRelease(source)
  }
  deinit { stop() }
}

// One flexible maintenance activity also covers missed session notifications.
// Only a pending change, startup or retry needs a short-lived timer.
final class LoginMonitor {
  private let origin = ContinuousClock.now
  private var now: TimeInterval {
    let elapsed = origin.duration(to: .now).components
    return Double(elapsed.seconds) + Double(elapsed.attoseconds) / 1e18
  }
  private var schedule = LoginSchedule()
  private var activity: NSBackgroundActivityScheduler?
  private var timer: Timer?
  private var active = false
  private var waiting = false
  private var inFlight: LoginSchedule.Reason?
  private let maintenance: () -> Void
  private let check: () -> Bool
  private lazy var signal = LoginSignal { [weak self] lost in
    guard let self, self.active else { return }
    self.schedule.signal(at: self.now)
    if lost {
      self.schedule.suspendWatcher()
      self.updateWatcher()
    }
    self.arm()
  }

  init(maintenance: @escaping () -> Void, check: @escaping () -> Bool) {
    self.maintenance = maintenance
    self.check = check
  }

  func configure(enabled: Bool, busy: Bool, justScanned: Bool = false) {
    waiting = busy
    if active != enabled || justScanned {
      active = enabled
      schedule = LoginSchedule()
      if enabled && !justScanned { schedule.request(at: now, delay: 12) }
      if enabled && justScanned { schedule.manualRead(at: now) }
      updateWatcher()
    }
    if activity == nil { scheduleMaintenance() }
    arm()
  }

  func stop() {
    active = false
    signal.stop()
    timer?.invalidate()
    timer = nil
    activity?.invalidate()
    activity = nil
    schedule = LoginSchedule()
    inFlight = nil
  }

  private func updateWatcher() {
    if !active || schedule.fallback {
      signal.stop()
    } else if !signal.start() {
      schedule.suspendWatcher()
    }
    scheduleMaintenance()
  }

  private func scheduleMaintenance() {
    guard activity?.interval != schedule.interval else { return }
    activity?.invalidate()
    let job = NSBackgroundActivityScheduler(identifier: "com.samspring.Staggert.maintenance")
    job.repeats = true
    job.interval = schedule.interval
    job.tolerance = schedule.interval * 0.1
    job.qualityOfService = .background
    activity = job
    job.schedule { [weak self, weak job] done in
      DispatchQueue.main.async {
        defer { done(.finished) }
        guard let self, let job, self.activity === job else { return }
        self.maintenance()
        if self.active && self.inFlight == nil && self.schedule.stale(at: self.now, after: 60) {
          self.schedule.request(at: self.now)
          self.arm()
        }
      }
    }
  }

  func catchUp(openingLogin: Bool = false) {
    guard active else { return }
    if schedule.stale(at: now, after: openingLogin ? 300 : nil) { schedule.request(at: now) }
    arm()
  }

  func requestCheck(delay: TimeInterval = 0) {
    guard active else { return }
    schedule.request(at: now, delay: delay)
    arm()
  }

  func finish(changed: Bool, retry: Bool) {
    guard let reason = inFlight else { return }
    inFlight = nil
    guard active else { return }
    if retry { schedule.failed(at: now) }
    else { schedule.completed(reason, changed: changed, at: now) }
    updateWatcher()
    // The store calls configure once more after clearing its busy flag.
  }

  private func arm() {
    timer?.invalidate()
    timer = nil
    guard active, !waiting, inFlight == nil, let deadline = schedule.deadline else { return }
    let timer = Timer(timeInterval: max(0, deadline - now), repeats: false) { [weak self] _ in
      guard let self, self.active, !self.waiting else { return }
      guard let reason = self.schedule.begin(at: self.now) else { self.arm(); return }
      self.inFlight = reason
      if !self.check() { self.inFlight = nil }
    }
    timer.tolerance = 1
    self.timer = timer
    RunLoop.main.add(timer, forMode: .common)
  }
}
