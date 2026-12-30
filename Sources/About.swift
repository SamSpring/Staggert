import SwiftUI
import UniformTypeIdentifiers

struct About: View {
  @ObservedObject var store: Store
  @State private var category: Source = .session
  @State private var review: SettingsBackup?
  @State private var feedback = ""
  @State private var failed = false
  @State private var hasUndo = false
  private var version: String {
    Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String ?? ""
  }
  func result(_ message: String, error: Bool = false) {
    feedback = message
    failed = error
    hasUndo = fileManager.fileExists(atPath: store.undoURL.path)
  }
  func backUp() {
    let panel = NSSavePanel()
    panel.allowedContentTypes = [.json]
    panel.nameFieldStringValue =
      "Staggert Settings " + String(Date().ISO8601Format().prefix(10)) + ".json"
    panel.prompt = "Back Up"
    guard panel.runModal() == .OK, let url = panel.url else { return }
    guard
      url.deletingLastPathComponent().resolvingSymlinksInPath().path
        != storage.resolvingSymlinksInPath().path
    else {
      result("Choose a folder outside Staggert’s live settings.", error: true)
      return
    }
    do {
      try SettingsBackup(store.plan).export(to: url)
      result("Verified backup saved in " + url.deletingLastPathComponent().lastPathComponent + ".")
    } catch { result("Backup failed. Choose another folder and try again.", error: true) }
  }
  func choose() {
    let panel = NSOpenPanel()
    panel.allowedContentTypes = [.json]
    panel.prompt = "Review Backup"
    guard panel.runModal() == .OK, let url = panel.url else { return }
    inspect(url)
  }
  func inspect(_ url: URL) {
    do {
      review = try SettingsBackup.load(url)
      result("")
    } catch { result("Choose a valid Staggert backup. Nothing changed.", error: true) }
  }
  var body: some View {
    VStack(alignment: .leading, spacing: 12) {
      if let backup = review {
        HStack {
          Text("Restore settings?").font(.headline)
          Spacer()
          Text(backup.created.formatted(date: .abbreviated, time: .shortened)).foregroundStyle(
            .secondary)
        }
        Text(
          "This replaces your plan and saves the current one for undo. Only restore files you trust."
        ).fixedSize(horizontal: false, vertical: true)
        Text(
          "\(backup.plan.rules.count + (backup.plan.loginItems?.count ?? 0)) rules  ·  \(backup.plan.delay.formatted()) s pause  ·  \(backup.plan.interval.formatted()) s spacing  ·  If open \(backup.plan.automatic ? "on" : "off")"
        ).fontWeight(.medium)
        Picker("Saved rules", selection: $category) {
          ForEach(Source.allCases, id: \.self) { source in
            Text("\(source.rawValue) · \(backup.plan.entries([],in:source).count)").tag(source)
          }
        }.pickerStyle(.segmented).labelsHidden()
        ScrollView {
          LazyVStack(alignment: .leading, spacing: 8) {
            if backup.plan.entries([], in: category).isEmpty { Text("No custom app rules") }
            ForEach(backup.plan.entries([], in: category)) { item in
              HStack {
                VStack(alignment: .leading) {
                  Text(item.name).fontWeight(.medium)
                  Text(item.path).font(.caption).foregroundStyle(.secondary).textSelection(.enabled)
                }
                Spacer()
                Text(backup.plan.rule(item, in: category).rawValue)
              }
            }
          }.padding(10).frame(maxWidth: .infinity, alignment: .leading)
        }.panel()
        HStack {
          Button("Cancel") {
            review = nil
            result("")
          }.keyboardShortcut(.cancelAction)
          Spacer()
          Button("Restore Settings") {
            do {
              try store.restore(backup)
              review = nil
              result("Settings restored. Review Next login.")
            } catch { result("Restore failed. Check disk space and try again.", error: true) }
          }.disabled(store.restoring || store.locked || store.busy).buttonStyle(.borderedProminent)
        }
      } else {
        HStack {
          VStack(alignment: .leading, spacing: 5) {
            Text("Staggert  \(version)").font(.headline)
            Text("Open your apps in stages at login.").foregroundStyle(.secondary)
          }
          Spacer()
          Link(destination: URL(string: "https://github.com/SamSpring/Staggert")!) {
            Label("GitHub", systemImage: "arrow.up.right.square")
          }
        }.padding(14).panel()
        #if PUBLIC_UPDATES
          UpdateControls(restoring: store.restoring)
        #endif
        VStack(alignment: .leading, spacing: 10) {
          Label("Settings", systemImage: "externaldrive").font(.headline)
          Text("Save rules, app paths, order and timing. Start at login stays with this Mac.")
            .foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
          HStack {
            Button(action: backUp) {
              Label("Back Up Settings…", systemImage: "square.and.arrow.up")
            }
            Button(action: choose) {
              Label("Restore Settings…", systemImage: "square.and.arrow.down")
            }.disabled(store.restoring || store.locked || store.busy)
            if hasUndo {
              Button("Undo Restore") { inspect(store.undoURL) }.disabled(store.restoring || store.locked || store.busy)
            }
          }
        }.padding(14).frame(maxWidth: .infinity, alignment: .leading).panel()
        HStack(spacing: 12) {
          Image(systemName: "cup.and.saucer.fill").font(.title).foregroundStyle(.orange)
          VStack(alignment: .leading, spacing: 4) {
            Text("Enjoying Staggert?").font(.headline)
            Text("A coffee helps keep it free.").foregroundStyle(.secondary)
          }
          Spacer()
          Button("Buy me a coffee") {
            if !workspace.open(URL(string: "https://ko-fi.com/samspring")!) {
              result("Couldn’t open Ko-fi in your browser.", error: true)
            }
          }.buttonStyle(.borderedProminent).help("Support Staggert on Ko-fi. Completely optional.")
        }.padding(14).panel()
      }
      if !feedback.isEmpty {
        Text(feedback).foregroundStyle(failed ? Color.orange : Color.secondary).lineLimit(2)
      }
    }.onAppear { hasUndo = fileManager.fileExists(atPath: store.undoURL.path) }
  }
}
