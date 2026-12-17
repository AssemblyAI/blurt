import AVFoundation
import BlurtAssemblyAI
import BlurtDesign
import BlurtEngine
import BlurtiOSCore
import SwiftUI

/// The first-run screen, in place of the tabs until Blurt is set up: the
/// wordmark, a headline, the three steps in a card, and where the keyboard's
/// mic goes in another. AssemblyAI comes first — a sign-in or a pasted key —
/// and can't be skipped, since nothing works without it; once it is in, the
/// user can start right away and finish the microphone and the keyboard later
/// from Settings, where the steps move.
struct SetupView: View {
  var coordinator: DictationCoordinator
  @Environment(\.scenePhase)
  private var scenePhase
  @AppStorage(SetupProgress.finishedKey)
  private var finished = false
  @State private var microphoneGranted = AVAudioApplication.shared.recordPermission == .granted
  @State private var keyboardSeen: Bool

  private var hasKey: Bool { coordinator.apiKey.hasAPIKey }

  /// What is left to do, in a line: the remaining steps, or the way in.
  private var headline: String {
    if hasKey {
      return "Two more steps and you can dictate anywhere."
    }
    return coordinator.account.isAvailable
      ? "Sign in to AssemblyAI to start dictating." : "Paste an AssemblyAI API key to start dictating."
  }

  var body: some View {
    ScrollView {
      VStack(alignment: .leading, spacing: DesignTokens.Metrics.appSectionGap) {
        Wordmark()
          .frame(height: DesignTokens.Metrics.appHeaderHeight)
        Text(headline)
          .headingFont(DesignTokens.Typography.sizeTitle)
          .foregroundStyle(BlurtBrand.text)
          .fixedSize(horizontal: false, vertical: true)
        // The keyboard sent the user here for Full Access (`blurt://setup`):
        // step 03 below is the one to finish, and no session starts until then.
        if coordinator.needsFullAccess {
          Text("The Blurt keyboard needs Full Access to dictate: finish step 03.")
            .bodyFont(DesignTokens.Typography.sizeCaption)
            .foregroundStyle(BlurtBrand.errorOrange)
            .fixedSize(horizontal: false, vertical: true)
        }
        stepsCard
        micCard
        if hasKey {
          Button("Start dictating") { finished = true }
            .buttonStyle(BrandButtonStyle())
          Text("You can finish these later in Settings.")
            .brandFootnote()
        }
      }
      .padding(.horizontal, DesignTokens.Metrics.appPagePad)
      .readableColumn()
      .padding(.bottom, DesignTokens.Metrics.appSectionGap)
    }
    .scrollDismissesKeyboard(.interactively)
    .page()
    .tint(BlurtBrand.accent)
    .onChange(of: scenePhase) { _, phase in
      if phase == .active { refresh() }
    }
  }

  /// The three steps, in a card under their eyebrow.
  private var stepsCard: some View {
    VStack(alignment: .leading, spacing: DesignTokens.Metrics.appStackGap) {
      Eyebrow("Set up Blurt")
      SetupSteps(
        hasKey: hasKey, microphoneGranted: microphoneGranted, keyboardSeen: keyboardSeen, refresh: refresh
      ) {
        KeyStep(apiKey: coordinator.apiKey, account: coordinator.account)
      }
    }
    .padding(DesignTokens.Metrics.appCardPad)
    .frame(maxWidth: .infinity, alignment: .leading)
    .card()
  }

  /// Where the keyboard's mic goes, chosen up front: the bottom row or the
  /// bar above the keys. Settings keeps the same choice.
  private var micCard: some View {
    VStack(alignment: .leading, spacing: DesignTokens.Metrics.appStackGap) {
      Eyebrow("Where should the mic go?")
      MicPlacementPicker(store: coordinator.store)
      Text("You can change this any time in Settings.")
        .brandFootnote()
    }
    .padding(DesignTokens.Metrics.appCardPad)
    .frame(maxWidth: .infinity, alignment: .leading)
    .card()
  }

  init(coordinator: DictationCoordinator) {
    self.coordinator = coordinator
    _keyboardSeen = State(initialValue: coordinator.store.keyboardEverSeen)
  }

  private func refresh() {
    microphoneGranted = AVAudioApplication.shared.recordPermission == .granted
    keyboardSeen = coordinator.store.keyboardEverSeen
    coordinator.apiKey.refreshStatus()
    coordinator.account.refreshStatus()
  }
}
