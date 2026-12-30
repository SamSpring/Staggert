import Cocoa

// System Events' login item dictionary. Ask for all properties in a single
// Apple event so rows cannot be mixed between separate column reads.
actor LoginReader {
  static let shared = LoginReader()
  private typealias Descriptor = NSAppleEventDescriptor
  private static let target = "com.apple.systemevents"

  private static func code(_ value: String) -> UInt32 {
    value.utf8.reduce(0) { ($0 << 8) | UInt32($1) }
  }

  private static func object(
    _ type: String, by form: String, selecting selection: Descriptor, in container: Descriptor
  ) throws -> Descriptor {
    let record = Descriptor.record()
    record.setDescriptor(Descriptor(typeCode: code(type)), forKeyword: code("want"))
    record.setDescriptor(Descriptor(enumCode: code(form)), forKeyword: code("form"))
    record.setDescriptor(selection, forKeyword: code("seld"))
    record.setDescriptor(container, forKeyword: code("from"))
    guard let object = record.coerce(toDescriptorType: code("obj ")) else {
      throw LoginFailure.incomplete
    }
    return object
  }

  static func request() throws -> NSAppleEventDescriptor {
    var ordinal = code("all ")
    guard let all = Descriptor(
      descriptorType: code("abso"), data: Data(bytes: &ordinal, count: MemoryLayout.size(ofValue: ordinal))
    ) else { throw LoginFailure.incomplete }
    let items = try object("logi", by: "indx", selecting: all, in: .null())
    let properties = try object("prop", by: "prop", selecting: Descriptor(typeCode: code("pALL")), in: items)
    let event = Descriptor(
      eventClass: code("core"), eventID: code("getd"),
      targetDescriptor: Descriptor(bundleIdentifier: target), returnID: -1, transactionID: 0)
    event.setParam(properties, forKeyword: code("----"))
    return event
  }

  static func decode(_ reply: NSAppleEventDescriptor) throws -> [NativeLogin] {
    let error = reply.paramDescriptor(forKeyword: code("errn"))?.int32Value ?? 0
    if error != 0 { throw NSError(domain: NSOSStatusErrorDomain, code: Int(error)) }
    guard let list = reply.paramDescriptor(forKeyword: code("----")),
      list.descriptorType == code("list") else { throw LoginFailure.incomplete }
    return try (0..<list.numberOfItems).map { index in
      guard let row = list.atIndex(index + 1),
        let name = row.forKeyword(code("pnam"))?.stringValue, !name.isEmpty,
        let path = row.forKeyword(code("ppth"))?.stringValue, path.hasPrefix("/"),
        let hidden = row.forKeyword(code("hidn")),
        [code("bool"), code("true"), code("fals")].contains(hidden.descriptorType)
      else { throw LoginFailure.incomplete }
      return NativeLogin(name: name, path: path, hidden: hidden.booleanValue)
    }
  }

  static func options(automatic: Bool) -> NSAppleEventDescriptor.SendOptions {
    guard automatic else { return [.waitForReply, .canInteract] }
    return [.waitForReply, .neverInteract, .init(rawValue: UInt(kAEDoNotPromptForUserConsent))]
  }

  func read(automatic: Bool) async throws -> [NativeLogin] {
    for attempt in 0...1 {
      do {
        let reply = try Self.request().sendEvent(
          options: Self.options(automatic: automatic), timeout: automatic ? 4 : 90)
        return try Self.decode(reply)
      } catch let error as LoginFailure {
        throw error
      } catch {
        switch (error as NSError).code {
        case Int(errAEEventNotPermitted), Int(errAEEventWouldRequireUserConsent):
          throw LoginFailure.access
        case Int(procNotFound) where attempt == 0:
          // A bundle-ID Apple event may find System Events cold. Only launch
          // the built-in copy, without a window or an activation request.
          let url = URL(fileURLWithPath: "/System/Library/CoreServices/System Events.app")
          guard Bundle(url: url)?.bundleIdentifier == Self.target else { throw LoginFailure.temporary }
          let configuration = NSWorkspace.OpenConfiguration()
          configuration.activates = false
          configuration.addsToRecentItems = false
          configuration.promptsUserIfNeeded = false
          do { _ = try await NSWorkspace.shared.openApplication(at: url, configuration: configuration) }
          catch { throw LoginFailure.temporary }
        default:
          throw LoginFailure.temporary
        }
      }
    }
    throw LoginFailure.temporary
  }
}
