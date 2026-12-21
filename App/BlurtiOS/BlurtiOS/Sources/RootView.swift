import AVFoundation
import BlurtiOSCore
import SwiftUI

/// The first-run setup screen until Blurt is set up, then the tabs
/// (`SetupProgress`). Whoever was already set up when this arrived goes
/// straight to the tabs: the check is taken once, at launch, so finishing the
/// last step on the setup screen doesn't yank it away mid-read.
///
/// Cover the tab content immediately when a session leaves the foreground.
struct RootView: View {
  var coordinator: DictationCoordinator
  @AppStorage(SetupProgress.finishedKey)
  private var finished = false
  @Environment(\.scenePhase)
  private var scenePhase
  @State private var wasSetUpAtLaunch: Bool

  /// Away from the front with a window on. `isOn` reads the machine, which
  /// observation doesn't track; the record it publishes is, so reading that
  /// too means a window closing on its own while the card is up — its time
  /// run out, a call — takes the card down with it.
  private var showsKeepOpen: Bool {
    _ = coordinator.window.state
    return scenePhase != .active && coordinator.window.isOn
  }

  var body: some View {
    ZStack {
      if SetupProgress.needsSetup(
        hasKey: coordinator.apiKey.hasAPIKey, isSetUp: wasSetUpAtLaunch, finished: finished
      ) {
        SetupView(coordinator: coordinator)
          .onOpenURL { coordinator.handle($0) }
      } else {
        MainView(coordinator: coordinator)
      }
      if showsKeepOpen {
        KeepOpenView(windowMinutes: coordinator.store.windowMinutes)
          .zIndex(1)
      }
    }
    // Shared across SetupView and MainView: finishing keyboard setup in Settings
    // and tapping the keyboard directly can hop onto SetupView before "Continue" is tapped, and `.blurtterms` links can arrive there too.
    .sheet(isPresented: Binding(get: { coordinator.needsConsent }, set: { coordinator.needsConsent = $0 })) {
      ConsentView(
        allow: { Task { await coordinator.grantConsent() } },
        decline: { coordinator.declineConsent() }
      )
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
    // Only an active dictation in Blurt needs its controls to stay visible.
    // The listening window can stay open for hours between recordings.
    .onChange(of: scenePhase == .active && coordinator.phase == .recording, initial: true) { _, recording in
      UIApplication.shared.isIdleTimerDisabled = recording
    }
    .onDisappear { UIApplication.shared.isIdleTimerDisabled = false }
    .onChange(of: scenePhase, initial: true) { _, phase in
      coordinator.publishKeyboardAccess()
      if phase == .active {
        coordinator.keyboardSetup = KeyboardRegistration().setup
        coordinator.microphoneDenied = AVAudioApplication.shared.recordPermission == .denied
      }
      if phase == .active, coordinator.sharesKeyboardAccess {
        Task {
          await coordinator.library.importKeyboardResults(
            from: KeyboardResult.directory,
            defaults: coordinator.defaults
          )
        }
      }
      if phase == .background {
        coordinator.sceneLeft()
        Task { await coordinator.library.flush() }
      }
    }
    // The Picture in Picture keeper's source layer, when that is the idle
    // mode: Picture in Picture is only possible for a layer on screen, so it
    // sits in the hierarchy whichever screen is up — a point tall, nothing to
    // see, nothing for VoiceOver — and the window can start under either.
    .safeAreaInset(edge: .bottom, spacing: 0) {
      if let keeper = coordinator.window.pictureInPictureKeeper {
        PictureInPictureSource(keeper: keeper)
          .frame(width: PictureInPictureKeeper.sourceSize.width, height: 1)
          .accessibilityHidden(true)
      }
    }
  }

  init(coordinator: DictationCoordinator) {
    self.coordinator = coordinator
    _wasSetUpAtLaunch = State(initialValue: coordinator.setupComplete)
  }
}
