#if PUBLIC_UPDATES
import Sparkle
import Combine
import SwiftUI

final class Updates: ObservableObject {
  static let shared = Updates()
  private let controller = SPUStandardUpdaterController(
    startingUpdater: false, updaterDelegate: nil, userDriverDelegate: nil)
  @Published private(set) var ready = false
  @Published private(set) var automatic = true
  private var startup: AnyCancellable?

  func start(after store: Store) {
    // Never ask to relaunch while the login queue is opening apps.
    startup = store.$restoring.filter { !$0 }.first().receive(on: RunLoop.main)
      .sink { [weak self] _ in
        guard let self else { return }
        controller.startUpdater()
        let updater = controller.updater
        updater.publisher(for: \.canCheckForUpdates).assign(to: &$ready)
        updater.publisher(for: \.automaticallyChecksForUpdates).assign(to: &$automatic)
      }
  }

  func setAutomatic(_ value: Bool) { controller.updater.automaticallyChecksForUpdates = value }
  func check() { if ready { controller.checkForUpdates(nil) } }
}

struct UpdateControls: View {
  @ObservedObject private var updates = Updates.shared
  var restoring: Bool
  var body: some View {
    VStack(alignment: .leading, spacing: 8) {
      HStack {
        Toggle("Automatic update checks", isOn: Binding(
          get: { updates.automatic }, set: updates.setAutomatic
        )).toggleStyle(.switch)
        Spacer()
        Button("Check for Updates…", action: updates.check).disabled(!updates.ready)
      }
      Text(restoring ? "Available after your apps open." : "You choose when to download and install.")
        .foregroundStyle(.secondary)
    }.padding(14).panel().disabled(restoring)
  }
}
#endif
