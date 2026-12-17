import AVFoundation
import BlurtAssemblyAI
import BlurtDesign
import BlurtEngine
import BlurtiOSCore
import SwiftUI

/// Presented from either tab. Controls write to the same stores the keyboard reads.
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
        setupSection
        keyboardSection
        listeningSection
        transcriptionSection
        if coordinator.connected { accountSection }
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

  @ViewBuilder private var setupSection: some View {
    if coordinator.connected {
      let seen = keyboardSeen && !coordinator.needsFullAccess
      if microphoneGranted, seen {
        Section {
          DisclosureGroup("Setup Checklist", isExpanded: $showsSetupSteps) {
            SetupSteps(microphoneGranted: true, keyboardSeen: true, refresh: refreshSetup)
          }
        }
      } else {
        SetupSteps(microphoneGranted: microphoneGranted, keyboardSeen: seen, refresh: refreshSetup)
      }
    }
  }

  private var keyboardSection: some View {
    Section {
      Toggle("Hands-Free Dictation", isOn: $autoDictate)
    } header: {
      Text("Keyboard").foregroundStyle(Color.primary)
    } footer: {
      Text("Start dictating when the Blurt keyboard appears. Tap Finish to insert your text.")
        .foregroundStyle(BlurtBrand.muted)
    }
  }

  private var listeningSection: some View {
    Section {
      Picker(selection: $windowMinutes) {
        ForEach([5, 15, 60], id: \.self) { minutes in
          Text(KeepOpen.duration(minutes: minutes)).tag(minutes)
        }
        Text("Until I stop it").tag(ListeningWindowMachine.untilStopped)
      } label: {
        VStack(alignment: .leading) {
          Text("Session Timeout")
          Text(
            windowMinutes == ListeningWindowMachine.untilStopped
              ? "Stop in Dictation." : "Starts after your last word."
          )
          .font(.footnote)
          .foregroundStyle(BlurtBrand.muted)
        }
      }
      .tint(BlurtBrand.muted)
      .onChange(of: windowMinutes) {
        // The window that is open takes the new length, not only the next one.
        coordinator.windowMinutesChanged()
      }
      Toggle(isOn: $airPodsMic) {
        VStack(alignment: .leading) {
          Text("Use AirPods Microphone")
          Text("The iPhone microphone keeps music in stereo. Changes apply next session.")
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
          ? "Applies your writing style and cleans up punctuation and wording."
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
        if account.isAvailable {
          if hasKey, !coordinator.apiKey.isKeyRejected {
            VStack(alignment: .leading) {
              Text("Connected with an API key")
              Text("Signing in replaces this key with one that renews automatically.")
                .font(.footnote).foregroundStyle(BlurtBrand.muted)
            }
          }
          AccountButton(account: account, action: .signIn, title: "Sign In with AssemblyAI", fillsRow: true)
            .buttonStyle(.borderedProminent)
            .controlSize(.large)
        }
        // A refused key reads like any other saved one, so say why the
        // keyboard sent the user here (inline: it clears once a key is saved).
        if coordinator.apiKey.isKeyRejected {
          Label(APIKeyDisplay.rejectedNote, systemImage: "exclamationmark.triangle").font(.callout)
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
          Text("Your dictation, word and time-saved totals go back to zero.")
        }
    } header: {
      Text("Data").foregroundStyle(Color.primary)
    } footer: {
      Text("Usage totals stay on this iPhone. Resetting them doesn’t delete saved dictations.")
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
