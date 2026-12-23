import BlurtEngine
import BlurtiOSCore
import SwiftUI

/// The first-run setup screen until Blurt is set up, then the tabs
/// (`SetupProgress`). Whoever was already set up when this arrived goes
/// straight to the tabs: the check is taken once, at launch, so finishing the
/// last step on the setup screen doesn't yank it away mid-read.
struct RootView: View {
  var coordinator: DictationCoordinator
  @AppStorage(SetupProgress.finishedKey)
  private var finished = false
  @Environment(\.scenePhase)
  private var scenePhase
  @State private var wasSetUpAtLaunch: Bool

  var body: some View {
    Group {
      if SetupProgress.needsSetup(
        hasKey: coordinator.apiKey.hasAPIKey, isSetUp: wasSetUpAtLaunch, finished: finished
      ) {
        SetupView(coordinator: coordinator)
          .onOpenURL { coordinator.handle($0) }
      } else {
        MainView(coordinator: coordinator)
      }
    }
    .sheet(item: Binding(get: { coordinator.pendingTermPack }, set: { coordinator.pendingTermPack = $0 })) { pack in
      ImportTermsView(pack: pack, store: coordinator.store)
    }
    .alert(
      "Couldn’t Import Key Terms",
      isPresented: Binding(
        get: { coordinator.termPackError != nil },
        set: { if !$0 { coordinator.termPackError = nil } }
      )
    ) {
      Button("OK") {
        // Nothing to do: the alert only explains, and dismisses itself.
      }
    } message: {
      Text(
        coordinator.termPackError == .tooLarge
          ? "Ask the sender to share a smaller list of key terms."
          : "Ask the sender to share the list again from Blurt."
      )
    }
    .onChange(of: coordinator.apiKey.hasAPIKey) {
      if !coordinator.apiKey.hasAPIKey { wasSetUpAtLaunch = false }
      coordinator.publishKeyboardAccess()
    }
    .onChange(of: coordinator.apiKey.isKeyRejected) { coordinator.publishKeyboardAccess() }
    .onChange(of: scenePhase, initial: true) { _, phase in
      coordinator.publishKeyboardAccess()
      if phase == .active {
        coordinator.keyboardSetup = KeyboardRegistration().setup
        Task { await coordinator.importKeyboardResults() }
      }
      if phase == .background {
        Task { await coordinator.library.flush() }
      }
    }
  }

  init(coordinator: DictationCoordinator) {
    self.coordinator = coordinator
    _wasSetUpAtLaunch = State(initialValue: coordinator.setupComplete)
  }
}
