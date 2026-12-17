import AVFoundation
import BlurtAssemblyAI
import BlurtDesign
import BlurtEngine
import BlurtiOSCore
import SwiftUI

/// Presented from any tab. Controls write to the same stores the keyboard reads.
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
  @State private var showsSetupSteps = false
  @State private var microphoneGranted = AVAudioApplication.shared.recordPermission == .granted
  @State private var keyboardSeen: Bool
  @Environment(\.scenePhase)
  private var scenePhase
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
        if !coordinator.connected { accountSection }
        if !setupComplete { setupSection }
        keyboardSection
        listeningSection
        transcriptionSection
        if coordinator.connected { accountSection }
        if setupComplete { setupSection }
        dataSection
        aboutSection
      }
      .compactForm()
      .navigationTitle("Settings")
      .navigationBarTitleDisplayMode(.inline)
      .toolbar {
        ToolbarItem(placement: .confirmationAction) { Button("Done") { dismiss() } }
      }
      .sheet(isPresented: $showsKeyEntry) { KeyEntryView(apiKey: coordinator.apiKey) }
      .onChange(of: scenePhase) { _, phase in
        if phase == .active { refreshSetup() }
      }
    }
  }

  private var setupComplete: Bool {
    microphoneGranted && keyboardSeen && !coordinator.needsFullAccess
  }

  @ViewBuilder private var setupSection: some View {
    if coordinator.connected {
      if setupComplete {
        Section {
          DisclosureGroup("Setup Checklist", isExpanded: $showsSetupSteps) {
            SetupSteps(microphoneGranted: true, keyboardSeen: true, refresh: refreshSetup)
          }
        }
      } else {
        SetupSteps(
          microphoneGranted: microphoneGranted,
          keyboardSeen: keyboardSeen && !coordinator.needsFullAccess,
          refresh: refreshSetup
        )
      }
    }
  }

  private var keyboardSection: some View {
    Section {
      Toggle("Hands-Free Dictation", isOn: $autoDictate)
    } header: {
      Text("Keyboard").foregroundStyle(Color.primary)
    } footer: {
      Text("Start dictating when the Blurt keyboard opens during a session.")
        .foregroundStyle(BlurtBrand.muted)
    }
  }

  private var listeningSection: some View {
    Section {
      Picker("Session Timeout", selection: $windowMinutes) {
        ForEach([5, 15, 60], id: \.self) { minutes in
          Text(KeepOpen.duration(minutes: minutes)).tag(minutes)
        }
        Text("Never").tag(ListeningWindowMachine.untilStopped)
      }
      .tint(BlurtBrand.muted)
      .onChange(of: windowMinutes) {
        // The window that is open takes the new length, not only the next one.
        coordinator.windowMinutesChanged()
      }
      Toggle(isOn: $airPodsMic) {
        VStack(alignment: .leading) {
          Text("Use AirPods Microphone")
          Text("Takes effect next session. Turn off to keep music in stereo.")
            .font(.footnote).foregroundStyle(BlurtBrand.muted)
        }
      }
      SoundPicker(coordinator: coordinator)
    } header: {
      Text("Listening").foregroundStyle(Color.primary)
    }
  }

  private var transcriptionSection: some View {
    Section {
      Toggle("Enhanced Transcripts", isOn: $enhancedTranscripts)
      OutputStyleLink()
    } header: {
      Text("Transcription").foregroundStyle(Color.primary)
    } footer: {
      Text(
        enhancedTranscripts
          ? "Applies your writing style and corrects punctuation."
          : "Turn on Enhanced Transcripts to use your writing style."
      )
      .foregroundStyle(BlurtBrand.muted)
    }
  }

  private var accountSection: some View {
    let account = coordinator.account
    let hasKey = coordinator.apiKey.hasAPIKey
    return Section {
      if let signedIn = account.status.statusText {
        Text(signedIn)
        AccountButton(account: account, action: .signOut, title: "Sign Out")
      } else {
        // A refused key reads like any other saved one, so say why the
        // keyboard sent the user here (inline: it clears once a key is saved).
        if coordinator.apiKey.isKeyRejected {
          Label(APIKeyDisplay.rejectedNote, systemImage: "exclamationmark.triangle")
            .labelStyle(.wrapping)
            .font(.callout)
        }
        if account.isAvailable {
          if hasKey, !coordinator.apiKey.isKeyRejected {
            VStack(alignment: .leading) {
              Text("Connected with an API key")
              Text("Sign in to replace this key with one that renews automatically.")
                .font(.footnote).foregroundStyle(BlurtBrand.muted)
            }
          }
          AccountButton(account: account, action: .signIn, title: "Sign In with AssemblyAI")
        }
        Button(hasKey ? "Replace API Key" : "Add API Key") { showsKeyEntry = true }
        ExternalLink(title: "Get a Free API Key", destination: APIKeyStore.dashboardURL)
      }
    } header: {
      Text(coordinator.apiKey.isKeyRejected ? "Reconnect to AssemblyAI" : "Account")
        .foregroundStyle(Color.primary)
    } footer: {
      if account.status != .signedOut {
        Text("Blurt renews your AssemblyAI key automatically.")
          .foregroundStyle(BlurtBrand.muted)
      }
    }
  }

  /// The stats card's totals, which live only on this phone.
  private var dataSection: some View {
    Section {
      Button("Reset Statistics", role: .destructive) { confirmsStatsReset = true }
        .confirmationDialog("Reset Statistics?", isPresented: $confirmsStatsReset, titleVisibility: .visible) {
          Button("Reset", role: .destructive) { DictationStats.reset() }
        } message: {
          Text("This resets all totals to zero. Your saved dictations won’t change.")
        }
    } header: {
      Text("Data").foregroundStyle(Color.primary)
    } footer: {
      Text("Statistics stay on this iPhone.")
        .foregroundStyle(BlurtBrand.muted)
    }
  }

  private var aboutSection: some View {
    Section {
      LabeledContent("Version", value: Self.version)
      ExternalLink(
        title: "Blurt on GitHub",
        destination: URL(string: "https://github.com/AssemblyAI/blurt") ?? URL(filePath: "/")
      )
      ExternalLink(title: "AssemblyAI Privacy Policy", destination: AIConsent.privacyPolicyURL)
    } header: {
      Text("About").foregroundStyle(Color.primary)
    } footer: {
      Text("Powered by AssemblyAI")
        .foregroundStyle(BlurtBrand.muted)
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
