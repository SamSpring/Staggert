import SwiftUI

struct QuickMenu: View {
  @ObservedObject var store: Store
  let capacity: Int
  let openWindow: () -> Void
  @State var source: Source = .session
  @State var query = ""
  @State private var page = 0

  var status: String {
    if !store.notice.isEmpty { return store.notice }
    if store.needsApproval { return "Allow Staggert in Login Items." }
    if store.locked { return "Handoff active · See Login" }
    if !store.login { return "Start at login is off" }
    if !store.plan.automatic { return "If open is off in Timing" }
    return "Next login · \(store.upcoming.count) queued"
  }

  var body: some View {
    let session = store.plan.entries(store.live, in: .session)
    let login = store.plan.entries(store.live, in: .login)
    let other = Set((source == .session ? login : session).map(\.id))
    let rows = (source == .session ? session : login).filter {
      query.isEmpty || $0.name.localizedCaseInsensitiveContains(query)
    }
    let offsets = store.plan.offsets(for: store.upcoming)
    let last = max(0, rows.count - 1) / capacity
    let current = min(page, last)
    let visible = rows.dropFirst(current * capacity).prefix(capacity)
    VStack(spacing: 10) {
      HStack {
        Image(nsImage: NSApp.applicationIconImage).resizable().frame(width: 28, height: 28)
        Text("Staggert").font(.title3.bold())
        Spacer()
        if store.restoring { Button("Stop queue", action: store.stop) }
        Button("Open Staggert", action: openWindow)
      }
      Picker("App list", selection: $source) {
        Text("Session Restore · \(session.count)").tag(Source.session)
        Text("Login Items · \(login.count)").tag(Source.login)
      }.labelsHidden().pickerStyle(.segmented)
      .onChange(of: source) { query = ""; page = 0 }
      HStack {
        Image(systemName: "magnifyingglass").foregroundStyle(.secondary)
        TextField("Find an app", text: $query).textFieldStyle(.plain)
          .onChange(of: query) { page = 0 }
        if !query.isEmpty {
          Button("Clear search", systemImage: "xmark.circle.fill") { query = "" }
            .labelStyle(.iconOnly).buttonStyle(.plain)
        }
        Text(status).font(.callout).foregroundStyle(.secondary).lineLimit(1).help(status)
      }
      Divider()
      VStack(spacing: 0) {
        if rows.isEmpty {
          Text(!query.isEmpty ? "No matching apps" : "Open Staggert to add apps.")
            .foregroundStyle(.secondary).frame(maxHeight: .infinity)
        }
        ForEach(visible) { app in
          HStack(spacing: 8) {
            Image(nsImage: workspace.icon(forFile: app.path)).resizable().frame(width: 28, height: 28)
            VStack(alignment: .leading, spacing: 2) {
              Text(app.name).fontWeight(.medium).truncationMode(.middle).help(app.path)
              let time = store.plan.onMac(app) ? "macOS" : offsets[app.id].map(seconds) ?? "Not queued"
              Text(time + otherRule(app, ids: other, source: source, plan: store.plan))
                .font(.caption.monospacedDigit()).foregroundStyle(.secondary)
            }.lineLimit(1)
            Spacer(minLength: 0)
            RulePicker(store: store, app: app, source: source).controlSize(.small).frame(width: 224).disabled(store.locked || store.busy)
          }.frame(height: 43)
          if app.id != visible.last?.id { Divider().padding(.leading, 36) }
        }
      }.frame(height: CGFloat(capacity * 44), alignment: .top)
      Divider()
      HStack {
        Text("Both lists share one schedule.").font(.callout).foregroundStyle(.secondary)
        Spacer()
        Button("Previous page", systemImage: "chevron.left") { page = current - 1 }
          .labelStyle(.iconOnly).disabled(current == 0)
        Text("\(current + 1) of \(last + 1)").monospacedDigit()
        Button("Next page", systemImage: "chevron.right") { page = current + 1 }
          .labelStyle(.iconOnly).disabled(current == last)
      }
    }.padding(14).frame(width: 460)
      .onChange(of: last) { page = min(page, last) }
  }
}

struct RulePicker: View {
  @ObservedObject var store: Store
  let app: Entry
  let source: Source

  var body: some View {
    Picker(app.name, selection: Binding(
      get: { store.plan.rule(app, in: source) },
      set: { value in store.edit { $0.configure(app, value, in: source) } })
    ) {
      ForEach(Rule.allCases.filter { source == .session || $0 != .reopen }, id: \.self) { rule in
        Text(rule.rawValue).tag(rule).help(rule.hint)
      }
    }.labelsHidden().pickerStyle(.segmented)
  }
}
