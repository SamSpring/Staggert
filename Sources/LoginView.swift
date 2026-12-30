import ServiceManagement
import SwiftUI

struct LoginView: View {
  @ObservedObject var store: Store
  @State private var tab = 0
  @State private var confirm: LoginTask?
  @State private var message = ""

  private var ownership: LoginOwnership { store.plan.ownership }
  private var sent: [Entry] { ownership.handedOff }
  private var pending: [Entry] { store.pendingHandoff }

  func review(_ task: LoginTask, _ description: String) {
    message = description
    confirm = task
  }

  func addException() {
    let panel = NSOpenPanel()
    panel.allowedContentTypes = [.applicationBundle]
    panel.directoryURL = URL(fileURLWithPath: "/Applications")
    panel.prompt = "Keep in macOS"
    if panel.runModal() == .OK, let url = panel.url,
      let app = NativeLogin(name: "", path: url.path, hidden: false).app {
      store.setException(app, keep: true)
    }
  }

  var body: some View {
    VStack(alignment: .leading, spacing: 10) {
      VStack(alignment: .leading, spacing: 7) {
        HStack {
          Label("Open at Login", systemImage: "power").font(.headline)
          Spacer()
          Text(sent.isEmpty ? "Staggert" : pending.isEmpty ? "macOS" : "Split between both")
            .foregroundStyle(.secondary)
        }
        Text("Move First and Always apps together. If open stays with Session Restore.")
          .fixedSize(horizontal: false, vertical: true)
        HStack {
          Button("Hand off to macOS (\(pending.count))") {
            review(.send, "macOS will start \(pending.count) apps without delays. Their saved rules and order will return when you switch back. Existing matching entries will also be managed.")
          }.disabled(pending.isEmpty)
          Button("Bring back to Staggert (\(sent.count))") {
            review(.bringBack, "Restore the saved launch rules for \(sent.count) apps and remove their matching Open at Login entries from macOS.")
          }.disabled(sent.isEmpty || !store.login)
          Spacer()
          if store.busy { ProgressView().controlSize(.small) }
        }
      }.padding(12).panel()
      VStack(alignment: .leading, spacing: 5) {
        Toggle("Automatically manage new login items", isOn: Binding(
          get: { ownership.automatic },
          set: { enabled in
            if enabled {
              review(.enable, "Staggert checks after changes and occasionally in the background. It adds new eligible apps to Always and removes their macOS entries. Existing apps stay in Exceptions. Helpers stay with macOS.")
            } else { store.stopImporting() }
          })).toggleStyle(.switch).font(.headline).disabled((store.locked || !store.login) && !ownership.automatic)
        Text(store.monitorPaused ? "Paused. Review the message below, then scan macOS to retry." : store.locked ? "Paused. Bring apps back before editing their rules." :
          !store.login ? "Enable Start at login to manage new apps or bring them back." :
          ownership.automatic ? "Checks after changes and periodically while Staggert runs. Helpers stay in macOS." :
          "Uses System Events with your permission. Background services stay untouched.")
          .font(.callout).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
      }.frame(maxWidth: .infinity, alignment: .leading).padding(12).panel()
      HStack {
        Picker("Review", selection: $tab) {
          Text("Handoff").tag(0)
          Text("Detected").tag(1)
          Text("Exceptions").tag(2)
        }.pickerStyle(.segmented).labelsHidden()
        if tab == 2 {
          Button("Add app…", action: addException).disabled(store.locked)
        } else {
          Button("Scan macOS") { tab = 1; store.transfer(.scan) }
        }
      }
      ScrollView {
        LazyVStack(alignment: .leading, spacing: 6) {
          if tab == 0 {
            if sent.isEmpty && pending.isEmpty { Text("No First or Always apps to move.") }
            ForEach(sent) { item in
              HStack {
                row(item, "Handed to macOS")
                Button("Restore rule only…") {
                  review(.release(item), "Restore the saved rule for \(item.name) without touching macOS? Use this if the item can’t be transferred. Check macOS for duplicates.")
                }.disabled(!store.login)
              }
            }
            ForEach(pending) { item in row(item, "Staggert") }
          } else if tab == 1 {
            Text("Scan shows direct apps that System Events can read. Helpers and hidden items stay in macOS.")
              .foregroundStyle(.secondary)
            ForEach(Array(store.nativeItems.enumerated()), id: \.offset) { _, item in
              if let app = item.app {
                HStack {
                  row(app, store.plan.onMac(app) ? "Handed off" : ownership.protects(app) ? "Exception" : "macOS")
                  if !store.locked && !ownership.protects(app) {
                    Button("Keep in macOS") { store.setException(app, keep: true) }
                    Button("Import") {
                      review(.importOne(app), "Move \(app.name) from macOS to Staggert? An existing First or Always rule is kept. Otherwise, this sets Login Items to Always.")
                    }.disabled(!store.login)
                  }
                }
              } else {
                Text(item.name + " · Managed separately").foregroundStyle(.secondary)
              }
            }
          } else {
            Text("These apps stay outside automatic transfers. Removing an exception allows import at the next scan.")
              .foregroundStyle(.secondary)
            ForEach(ownership.exceptions) { app in
              HStack {
                row(app, "")
                Button("Remove exception") { store.setException(app, keep: false) }.disabled(store.locked)
              }
            }
          }
        }.padding(10).frame(maxWidth: .infinity, alignment: .leading)
      }.panel()
      HStack {
        Text(store.transferInfo.isEmpty ? "Staggert’s own login switch stays separate." : store.transferInfo)
          .font(.callout).lineLimit(3).help(store.transferInfo)
        Spacer()
        Button("macOS Login Items…") { SMAppService.openSystemSettingsLoginItems() }
      }
    }.disabled(store.busy || store.restoring)
      .onAppear { store.openedLogin() }
      .alert("Change login management?", isPresented: Binding(
        get: { confirm != nil }, set: { if !$0 { confirm = nil } }
      ), presenting: confirm) { task in
        Button("Cancel", role: .cancel) {}
        Button("Continue") { store.transfer(task) }
      } message: { _ in Text(message) }
  }

  func row(_ app: Entry, _ detail: String) -> some View {
    HStack {
      Image(nsImage: workspace.icon(forFile: app.path)).resizable().frame(width: 24, height: 24)
      Text(app.name).lineLimit(1).truncationMode(.middle).help(app.path)
      Spacer()
      Text(detail).foregroundStyle(.secondary)
    }.frame(height: 28)
  }
}
