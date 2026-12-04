import AVFoundation
import BlurtAssemblyAI
import BlurtDesign
import BlurtEngine
import BlurtiOSCore
import SwiftUI

/// Everything adjustable, grouped the way the Mac's Settings are: the keyboard
/// (hands-free), listening, transcription, the account, and about — a form
/// on the brand's page, its sections under mono eyebrows. Presented from
/// either tab's gear.
struct SettingsView: View {
  private static var version: String {
    let short = Bundle.main.shortVersion ?? "?"
    let build = Bundle.main.buildNumber ?? "?"
    return "\(short) (\(build))"
  }

  var coordinator: DictationCoordinator
  @Environment(\.dismiss)
  private var dismiss
  @State private var showsKeyEntry = false
  @State private var confirmsStatsReset = false
  @State private var showsTypingTest = false
  @State private var showsSetupSteps = false
  @State private var microphoneGranted = AVAudioApplication.shared.recordPermission == .granted
  @State private var keyboardSeen: Bool
  @Environment(\.scenePhase)
  private var scenePhase
  @AppStorage(TypingSpeed.defaultsKey)
  private var typingSpeed: Double = 0
  @AppStorage(SettingSwitch.Kind.enhancedTranscripts.defaultsKey)
  private var enhancedTranscripts = SettingSwitch.Kind.enhancedTranscripts.defaultValue
  // The App Group's settings, read and written in place, as the keyboard and
  // the listening window read them (`SharedStore`'s getters keep these
  // defaults) — in the coordinator's store, so bound in `init`.
  @AppStorage private var autoDictate: Bool
  @AppStorage private var windowMinutes: Int
  @AppStorage private var airPodsMic: Bool

  var body: some View {
    NavigationStack {
      Form {
        setupSection
        keyboardSection
        listeningSection
        transcriptionSection
        accountSection
        dataSection
        aboutSection
      }
      .brandForm()
      .navigationTitle("Settings")
      .navigationBarTitleDisplayMode(.inline)
      .toolbar {
        ToolbarItem(placement: .confirmationAction) { Button("Done") { dismiss() } }
      }
      .sheet(isPresented: $showsKeyEntry) { KeyEntryView(apiKey: coordinator.apiKey) }
      // On the form, not on a section: a section's modifiers apply to each of
      // its rows, so a cover there was presented once per row at the same time.
      .fullScreenCover(isPresented: $showsTypingTest) { TypingTestView() }
      .onChange(of: scenePhase) { _, phase in
        if phase == .active { refreshSetup() }
      }
      .confirmationDialog("Reset statistics?", isPresented: $confirmsStatsReset, titleVisibility: .visible) {
        Button("Reset", role: .destructive) { DictationStats.reset() }
      } message: {
        Text("Your dictation, word and time-saved totals go back to zero.")
      }
    }
    .tint(BlurtBrand.accent)
  }

  /// The first-run steps, kept here once the app is set up: folded to a line
  /// while everything is done, open while
  /// something (the microphone, the keyboard) is still missing.
  private var setupSection: some View {
    let isSetUp = coordinator.apiKey.hasAPIKey && microphoneGranted && keyboardSeen
    return Section {
      if isSetUp {
        HStack {
          Text("Blurt is set up")
          // Decoration: the text beside it already says so.
          Image(systemName: "checkmark").foregroundStyle(BlurtBrand.accent).accessibilityHidden(true)
          Spacer()
          Button(showsSetupSteps ? "Hide steps" : "Show steps") { showsSetupSteps.toggle() }
            .bodyFont(DesignTokens.Typography.sizeCaption, bold: true)
            .foregroundStyle(BlurtBrand.accent)
            .buttonStyle(.plain)
        }
      }
      if !isSetUp || showsSetupSteps {
        SetupSteps(
          hasKey: coordinator.apiKey.hasAPIKey,
          microphoneGranted: microphoneGranted,
          keyboardSeen: keyboardSeen,
          refresh: refreshSetup
        ) {
          VStack(alignment: .leading, spacing: DesignTokens.Metrics.appChipGap) {
            if coordinator.account.isAvailable {
              AccountButton(
                account: coordinator.account, action: .signIn, title: "Sign in with AssemblyAI", brand: .primary
              )
            }
            Button("Add an API key") { showsKeyEntry = true }
              .buttonStyle(BrandButtonStyle(role: coordinator.account.isAvailable ? .secondary : .primary))
          }
        }
        .padding(.vertical, DesignTokens.Metrics.appRowPadY)
      }
    } header: {
      Eyebrow("Setup")
    }
  }

  /// The keyboard is Apple's; what is Blurt's to set is where its mic goes —
  /// the same choice as onboarding's — and whether it starts dictating on
  /// its own.
  private var keyboardSection: some View {
    Section {
      MicPlacementPicker(store: coordinator.store)
        .listRowInsets(
          EdgeInsets(
            top: DesignTokens.Metrics.appStackGap,
            leading: DesignTokens.Metrics.appStackGap,
            bottom: DesignTokens.Metrics.appStackGap,
            trailing: DesignTokens.Metrics.appStackGap
          )
        )
      Toggle("Hands-free", isOn: $autoDictate)
    } header: {
      Eyebrow("Keyboard")
    } footer: {
      Text(
        "Hands-free starts dictating the moment the Blurt keyboard comes up in a text field; tap the mic to stop. "
          + "The keyboard picks up a change the next time it appears."
      )
    }
  }

  private var listeningSection: some View {
    Section {
      Picker("Keep listening for", selection: $windowMinutes) {
        ForEach([5, 15, 60], id: \.self) { minutes in
          Text(KeepOpen.duration(minutes: minutes)).tag(minutes)
        }
        Text("Until I stop it").tag(0)
      }
      .onChange(of: windowMinutes) {
        // The window that is open takes the new length, not only the next one.
        coordinator.windowMinutesChanged()
      }
      Toggle("Use AirPods mic", isOn: $airPodsMic)
    } header: {
      Eyebrow("Listening")
    } footer: {
      Text(
        "How long a session stays on with nobody dictating, counted from the last word, so the keyboard can start "
          + "without opening Blurt. With AirPods, the phone's own mic is used and music stays stereo; "
          + "Use AirPods mic takes theirs instead, from the next session."
      )
    }
  }

  private var transcriptionSection: some View {
    Section {
      Toggle("Enhanced transcripts", isOn: $enhancedTranscripts)
      NavigationLink("Output styles") { StylesView() }
    } header: {
      Eyebrow("Transcription")
    } footer: {
      Text("Enhanced transcripts clean up punctuation and wording.")
    }
  }

  /// Signed in: who, and Sign out (the key is then the connection's, renewed
  /// on its own). Signed out without a key: Sign in first, then Add an API
  /// key. With a pasted key: the nudge to sign in (`SignInNudge`) above the
  /// key's own rows, since signing in replaces it.
  private var accountSection: some View {
    let account = coordinator.account
    let hasKey = coordinator.apiKey.hasAPIKey
    return Section {
      if let signedIn = account.status.statusText {
        Text(signedIn)
        AccountButton(account: account, action: .signOut, title: "Sign out")
      } else {
        if account.isAvailable, hasKey {
          SignInNudge(account: account)
        } else if account.isAvailable {
          AccountButton(account: account, action: .signIn, title: "Sign in with AssemblyAI")
        }
        // A refused key reads like any other saved one, so say why the
        // keyboard sent the user here (inline: it clears once a key is saved).
        if coordinator.apiKey.isKeyRejected {
          Text(APIKeyDisplay.rejectedNote).bodyFont(DesignTokens.Typography.sizeCaption).foregroundStyle(
            BlurtBrand.errorOrange
          )
        }
        Button(hasKey ? "Replace the API key" : "Add an API key") { showsKeyEntry = true }
        Link("Get a free key", destination: APIKeyStore.dashboardURL)
      }
    } header: {
      Eyebrow("Account")
    } footer: {
      if account.status != .signedOut {
        Text("Blurt uses a key made for your AssemblyAI account and renews it on its own.")
      }
    }
  }

  /// The stats card's totals, which live only on this phone.
  private var dataSection: some View {
    Section {
      Button("Reset statistics", role: .destructive) { confirmsStatsReset = true }
    } header: {
      Eyebrow("Data")
    } footer: {
      Text("Dictations, words and time saved are counted on this phone and never sent.")
    }
  }

  private var aboutSection: some View {
    Section {
      LabeledContent("Version", value: Self.version)
      Link("Blurt on GitHub", destination: URL(string: "https://github.com/AssemblyAI/blurt") ?? URL(filePath: "/"))
      Link("AssemblyAI's privacy policy", destination: AIConsent.privacyPolicyURL)
      Text("Powered by AssemblyAI").foregroundStyle(BlurtBrand.muted)
      // The easter egg: a link, not a button, so it stays a find rather than
      // another call to action. Its result becomes time saved's typing speed.
      Button {
        showsTypingTest = true
      } label: {
        Label("How fast can you type?", systemImage: "keyboard")
          .labelStyle(.wrapping)
      }
      .foregroundStyle(BlurtBrand.accent)
      if typingSpeed > 0 {
        Button("Using your \(Int(typingSpeed)) wpm · Reset to average") { TypingSpeed.resetToAverage() }
          .bodyFont(DesignTokens.Typography.sizeCaption)
          .foregroundStyle(BlurtBrand.muted)
      }
    } header: {
      Eyebrow("About")
    }
  }

  init(coordinator: DictationCoordinator) {
    self.coordinator = coordinator
    let store = coordinator.store
    _keyboardSeen = State(initialValue: store.keyboardEverSeen)
    _autoDictate = AppStorage(wrappedValue: false, BlurtShared.Key.autoDictate, store: store.defaults)
    _windowMinutes = AppStorage(
      wrappedValue: SharedStore.defaultWindowMinutes, BlurtShared.Key.windowMinutes, store: store.defaults
    )
    _airPodsMic = AppStorage(wrappedValue: false, BlurtShared.Key.airPodsMic, store: store.defaults)
  }

  private func refreshSetup() {
    microphoneGranted = AVAudioApplication.shared.recordPermission == .granted
    keyboardSeen = coordinator.store.keyboardEverSeen
    coordinator.apiKey.refreshStatus()
    coordinator.account.refreshStatus()
  }
}
