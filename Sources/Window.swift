import ServiceManagement
import SwiftUI

struct Dashboard: View {
  @ObservedObject var store: Store
  @State var page = 0
  @State private var search = ""
  @State var source: Source = .session
  @State private var filter = 0
  @Environment(\.colorScheme) var scheme
  var accent: Color { scheme == .dark ? Color.mint : Color(red: 0.02, green: 0.4, blue: 0.48) }
  var body: some View {
    VStack(spacing: 12) {
      HStack(spacing: 10) {
        Image(nsImage: NSApp.applicationIconImage).resizable().frame(width: 52, height: 52)
        VStack(alignment: .leading, spacing: 3) {
          Text("Staggert").font(.system(size: 23, weight: .bold, design: .rounded))
          Text(store.restoring ? "Opening apps…" : "\(store.upcoming.count) apps in your plan")
            .foregroundStyle(.secondary)
        }
        Spacer()
        if store.restoring { Button("Stop queue", action: store.stop) }
        Toggle("Start at login", isOn: Binding(get: { store.login }, set: store.toggleLogin))
          .toggleStyle(.switch)
      }
      Picker("View", selection: $page) {
        Text("Apps").tag(0)
        Text("Timing").tag(1)
        Text("Next login").tag(2)
        Text("Last login").tag(3)
        Text("About").tag(4)
      }.labelsHidden().pickerStyle(.segmented).controlSize(.large)
      if store.needsApproval || !store.notice.isEmpty {
        HStack {
          Text(store.needsApproval ? "Allow Staggert in Login Items." : store.notice)
            .foregroundStyle(.orange).lineLimit(2)
          Spacer()
          if store.needsApproval {
            Button("Login Items") { SMAppService.openSystemSettingsLoginItems() }
          }
        }
      }
      Group {
        switch page {
        case 1: timing
        case 2: preview
        case 3: history
        case 4: About(store: store)
        default: apps
        }
      }.frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
      Divider()
      HStack {
        Menu {
          Button("macOS Login Items…") { SMAppService.openSystemSettingsLoginItems() }
          Button("About Staggert") { page = 4 }
          Divider()
          Button("Quit Staggert") { NSApp.terminate(nil) }.keyboardShortcut("q")
        } label: {
          Image(systemName: "gearshape")
        }.menuStyle(.borderlessButton).fixedSize().accessibilityLabel("More options")
        Text(
          store.login
            ? "Leave “Reopen windows” off when restarting."
            : "Start at login is off. No automatic restore."
        ).foregroundStyle(.secondary)
        Spacer()
        Button("Done") { NSApp.keyWindow?.close() }.keyboardShortcut(.defaultAction)
      }
    }.padding(.horizontal, 18).padding(.vertical, 14).tint(accent)
      .frame(width: 600).frame(maxHeight: .infinity, alignment: .top)
      .background(Color(nsColor: .windowBackgroundColor))
  }
  func icon(_ a: Entry) -> some View {
    Image(nsImage: workspace.icon(forFile: a.path)).resizable().frame(width: 30, height: 30)
  }
  func selector(_ counts: [Source: Int]) -> some View {
    Picker("App list", selection: $source) {
      ForEach(Source.allCases, id: \.self) { item in
        Text("\(item.rawValue)  ·  \(counts[item] ?? 0)").tag(item)
      }
    }.labelsHidden().pickerStyle(.segmented).controlSize(.large)
      .onChange(of: source) { _, _ in
        search = ""
        filter = 0
      }
  }
  func otherRule(_ a: Entry, ids: Set<String>) -> String {
    guard ids.contains(a.id) else { return "" }
    let other: Source = source == .session ? .login : .session
    let rule = store.plan.rule(a, in: other)
    return "  ·  " + (other == .login ? "Login " : "Session ")
      + (rule == .exclude ? "off" : rule.rawValue)
  }
  func helpText() -> String {
    if source == .login {
      return "Login Items can launch even when you quit the app before logging out."
    }
    if !store.plan.automatic { return "If open is disabled in Timing. First and Always still run." }
    return "If open restores apps you left open. Each app restores its own windows."
  }
  func pacing(_ list: [Entry]) -> String {
    let first = list.prefix { store.plan.priority($0) == 0 }.count
    let rest = list.count - first
    if list.isEmpty { return "Choose First or Always to include closed apps." }
    if first == 0 {
      return "Always and If open share the list order, spaced " + seconds(store.plan.interval)
        + " apart."
    }
    let begin = first == 1 ? "First starts immediately" : "First apps start 0.5 s apart"
    if rest == 0 { return begin + "." }
    return begin + ", then a " + seconds(store.plan.delay) + " pause, then one app every "
      + seconds(store.plan.interval) + "."
  }
  var apps: some View {
    let session = store.plan.entries(store.live, in: .session)
    let login = store.plan.entries(store.live, in: .login)
    let rows = source == .session ? session : login
    let otherIDs = Set((source == .session ? login : session).map(\.id))
    let list = store.upcoming
    let offsets = store.plan.offsets(for: list)
    let filtered = rows.filter { a in
      (search.isEmpty || a.name.localizedCaseInsensitiveContains(search))
        && (filter == 0
          || (filter == 1
            ? store.plan.rule(a, in: source) == .exclude
            : store.plan.rule(a, in: source) != .exclude))
    }
    return VStack(spacing: 8) {
      selector([.session: session.count, .login: login.count])
      VStack(alignment: .leading, spacing: 4) {
        HStack {
          Label("Launch order runs top to bottom", systemImage: "arrow.down").font(.headline)
          Spacer()
          Text("Time from Staggert’s launch").foregroundStyle(.secondary)
        }
        Text(helpText()).foregroundStyle(.secondary)
      }.frame(maxWidth: .infinity, alignment: .leading)

      HStack {
        TextField("Find an app", text: $search).textFieldStyle(.roundedBorder)
        Picker("Show", selection: $filter) {
          Text("All").tag(0)
          Text("Enabled").tag(2)
          Text("Excluded").tag(1)
        }.labelsHidden().pickerStyle(.segmented).fixedSize()
        Button {
          if store.add(to: source) {
            search = ""
            filter = 2
          }
        } label: {
          Label("Add apps", systemImage: "plus")
        }.help(source == .login ? "Add a login item" : "Add an If open rule")
      }
      if filtered.isEmpty {
        empty(
          "magnifyingglass", "No matching apps",
          filter == 1
            ? "Choose Exclude in All to keep an app out." : "Try another search or add an app.")
      } else {
        ScrollView {
          LazyVStack(spacing: 0) {
            ForEach(filtered) { a in
              HStack(spacing: 7) {
                icon(a)
                VStack(alignment: .leading, spacing: 1) {
                  Text(a.name).fontWeight(.medium).lineLimit(1).truncationMode(.middle).help(a.path)
                  let time = offsets[a.id].map(seconds) ?? "Not queued"
                  Text(time + otherRule(a, ids: otherIDs))
                    .font(.caption.monospacedDigit()).foregroundStyle(accent).lineLimit(1)
                }
                Spacer(minLength: 0)
                if let i = rows.firstIndex(of: a) {
                  HStack(spacing: 5) {
                    ForEach([-1, 1], id: \.self) { delta in
                      Button {
                        store.edit { $0.move(a, by: delta, in: source, live: store.live) }
                      } label: {
                        Image(systemName: delta == -1 ? "chevron.up" : "chevron.down").frame(
                          width: 16, height: 24)
                      }.buttonStyle(.plain)
                        .disabled(
                          !search.isEmpty || filter != 0 || !rows.indices.contains(i + delta)
                            || store.plan.priority(rows[i + delta]) != store.plan.priority(a)
                        )
                        .help(delta == -1 ? "Move earlier" : "Move later")
                        .accessibilityLabel("Move \(a.name) " + (delta == -1 ? "earlier" : "later"))
                    }
                  }
                }
                Picker(
                  a.name,
                  selection: Binding(
                    get: { store.plan.rule(a, in: source) },
                    set: { v in store.edit { $0.configure(a, v, in: source) } })
                ) {
                  ForEach(Rule.allCases.filter { source == .session || $0 != .reopen }, id: \.self)
                  { r in Text(r.rawValue).tag(r).help(r.hint) }
                }.labelsHidden().pickerStyle(.segmented).frame(width: 278)
                Button {
                  store.edit { $0.remove(a, from: source) }
                } label: {
                  Image(
                    systemName: source == .login ? "minus.circle" : "arrow.uturn.backward.circle"
                  ).frame(width: 18, height: 23)
                }
                .buttonStyle(.plain).help(
                  source == .login ? "Remove this login item" : "Reset the session rule to If open"
                )
                .accessibilityLabel((source == .login ? "Remove login item " : "Reset ") + a.name)
                .disabled(
                  source == .session && store.plan.rules[a.id] == nil
                    && !store.plan.order.contains(a.id))
              }.padding(.horizontal, 9).frame(height: 44)
              if a.id != filtered.last?.id { Divider().padding(.leading, 46) }
            }
          }
        }.panel().id(source)
      }
      Text("Both lists share one schedule. If both request an app, it opens once.")
        .foregroundStyle(.secondary).frame(maxWidth: .infinity, alignment: .leading)
      HStack {
        Text("Other launchers can start apps independently.").foregroundStyle(.secondary)
        Spacer()
        Button("macOS Login Items…") { SMAppService.openSystemSettingsLoginItems() }.buttonStyle(
          .link)
      }
    }
  }
  func slider(
    _ title: String, _ key: WritableKeyPath<Plan, Double>, _ range: ClosedRange<Double>,
    _ step: Double
  ) -> some View {
    HStack(spacing: 15) {
      Text(title).frame(width: 148, alignment: .leading)
      Slider(
        value: Binding(
          get: { store.plan[keyPath: key] }, set: { v in store.edit { $0[keyPath: key] = v } }),
        in: range, step: step
      )
      .accessibilityLabel(title)
      Text(seconds(store.plan[keyPath: key])).monospacedDigit().fontWeight(.medium).frame(
        width: 52, alignment: .trailing)
    }
  }
  func seconds(_ n: Double) -> String {
    n.formatted(.number.precision(.fractionLength(0...1))) + " s"
  }
  var timing: some View {
    VStack(alignment: .leading, spacing: 12) {
      VStack(alignment: .leading, spacing: 10) {
        Toggle(
          "Reopen apps from the previous session",
          isOn: Binding(
            get: { store.plan.automatic }, set: { v in store.edit { $0.automatic = v } })
        )
        .toggleStyle(.switch).font(.headline).frame(maxWidth: .infinity, alignment: .leading)
        Text("Turn this off to launch only First and Always apps.").foregroundStyle(.secondary)
      }.padding(14).panel()
      VStack(alignment: .leading, spacing: 13) {
        HStack {
          Label("Launch timing", systemImage: "timer").font(.headline)
          Spacer()
          Button("Use defaults") {
            store.edit {
              $0.delay = 12
              $0.interval = 2.5
            }
          }
        }
        Text("First apps start half a second apart. The pause follows the last one.")
          .foregroundStyle(.secondary)
        slider("Pause after First", \.delay, 0...60, 1)
        slider("Between other apps", \.interval, 0.5...15, 0.5)
      }.padding(14).panel()
      HStack {
        VStack(alignment: .leading, spacing: 4) {
          Text("Other login items").font(.headline)
          Text("macOS runs these separately from Staggert.").foregroundStyle(.secondary)
        }
        Spacer()
        Button("Open Login Items…") { SMAppService.openSystemSettingsLoginItems() }
      }.padding(14).panel()
    }
  }
  var preview: some View {
    let all = store.upcoming
    let offsets = store.plan.offsets(for: all)
    let open = Set(store.live.map(\.id))
    let grouped = Dictionary(
      uniqueKeysWithValues: Source.allCases.map { category in
        (category, all.filter { store.plan.sources($0, open: open).contains(category) })
      })
    let list = grouped[source] ?? []
    return VStack(alignment: .leading, spacing: 9) {
      selector(grouped.mapValues { $0.count })
      Text(pacing(all)).font(.headline)
      Text("Shared apps appear in both previews at the same time and open once.").foregroundStyle(
        .secondary)
      Text("Planned times from Staggert’s launch. Apps already running are skipped.")
        .foregroundStyle(.secondary)
      if list.isEmpty {
        empty("clock", "No apps queued", "Choose First or Always to include an app.")
      } else {
        ScrollView {
          LazyVStack(spacing: 0) {
            ForEach(Array(list.enumerated()), id: \.element.id) { i, a in
              HStack(spacing: 12) {
                Text(seconds(offsets[a.id] ?? 0)).monospacedDigit().foregroundStyle(accent).frame(
                  width: 65, alignment: .trailing)
                icon(a)
                Text(a.name).lineLimit(1)
                Spacer()
                Text(
                  fileManager.fileExists(atPath: a.path)
                    ? store.plan.rule(a, in: source).rawValue : "Missing"
                ).foregroundStyle(.secondary)
              }.frame(height: 42).padding(.horizontal, 12)
              if i + 1 < list.count { Divider() }
            }
          }
        }.panel().id(source)
      }
    }
  }
  var history: some View {
    Group {
      if store.activity.isEmpty {
        empty(
          "clock.arrow.circlepath", "No login recorded yet",
          "After your next login, see what opened and what was skipped.")
      } else {
        ScrollView {
          VStack(alignment: .leading, spacing: 12) {
            ForEach(Array(store.activity.enumerated()), id: \.offset) { _, line in
              Label(
                line, systemImage: line.hasPrefix("Opened") ? "checkmark.circle" : "info.circle"
              ).textSelection(.enabled)
            }
          }.padding().frame(maxWidth: .infinity, alignment: .leading)
        }.panel()
      }
    }
  }
  func empty(_ image: String, _ title: String, _ caption: String) -> some View {
    VStack(spacing: 9) {
      Image(systemName: image).font(.largeTitle).foregroundStyle(accent)
      Text(title).font(.headline)
      Text(caption).foregroundStyle(.secondary)
    }.frame(maxWidth: .infinity, maxHeight: .infinity).panel()
  }
}
extension View {
  func panel() -> some View {
    background(Color(nsColor: .controlBackgroundColor)).clipShape(
      RoundedRectangle(cornerRadius: 12)
    )
    .overlay(RoundedRectangle(cornerRadius: 12).stroke(Color.primary.opacity(0.1)))
  }
}
