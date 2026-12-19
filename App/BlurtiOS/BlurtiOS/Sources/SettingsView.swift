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
  @State private var confirmsSetupReset = false
  @State private var resettingSetup = false
  @State private var resetError: String?
  @State private var showsSetupSteps = false
  private var checklist = SetupChecklist()
  @Environment(\.scenePhase)
  private var scenePhase
  @AppStorage private var enhancedTranscripts: Bool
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
        if !steps.complete { setupSection }
        keyboardSection
        listeningSection
        transcriptionSection
        if coordinator.connected { accountSection }
        if steps.complete { setupSection }
        dataSection
        aboutSection
      }
      .compactForm()
      .navigationTitle("Settings")
      .navigationBarTitleDisplayMode(.inline)
      .toolbar {
        ToolbarItem(placement: .confirmationAction) { Button("Done") { dismiss() } }
      }
      .disabled(resettingSetup)
      .interactiveDismissDisabled(resettingSetup)
      .sheet(isPresented: $showsKeyEntry) { KeyEntryView(apiKey: coordinator.apiKey) }
      .onChange(of: scenePhase) { _, phase in
        if phase == .active { checklist.refresh(coordinator) }
      }
    }
  }

  private var steps: SetupSteps { checklist.steps(for: coordinator) }

  @ViewBuilder private var setupSection: some View {
    if coordinator.connected {
      if steps.complete {
        Section {
          DisclosureGroup("Setup Checklist", isExpanded: $showsSetupSteps) {
            steps
          }
        }
      } else {
        steps
      }
    }
  }

  private var keyboardSection: some View {
    Section {
      Toggle("Hands-Free Dictation", isOn: $autoDictate)
    } header: {
      Text("Keyboard").foregroundStyle(Color.primary)
    } footer: {
      Text("Start dictating automatically when you open the Blurt keyboard during a session.")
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
          Text("Turn this off to keep music in stereo. Changes apply to your next session.")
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
      OutputStyleLink(styles: ObservedStyles(defaults: coordinator.defaults))
    } header: {
      Text("Transcription").foregroundStyle(Color.primary)
    } footer: {
      Text(
        enhancedTranscripts
          ? "Blurt removes filler words and applies your writing style."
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
              Text("Sign in to use an API key that renews automatically.")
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
        Text("Blurt automatically renews your AssemblyAI API key.")
          .foregroundStyle(BlurtBrand.muted)
      }
    }
  }

  /// Setup and statistics reset independently. Both keep the Library.
  private var dataSection: some View {
    Section {
      Button(resettingSetup ? "Resetting…" : "Reset Setup…", role: .destructive) {
        confirmsSetupReset = true
      }
      .alert("Reset setup?", isPresented: $confirmsSetupReset) {
        Button("Cancel", role: .cancel) {
          // Keep the current setup.
        }
        Button("Reset Setup", role: .destructive) {
          resettingSetup = true
          Task {
            resetError = await coordinator.resetSetup()
            resettingSetup = false
            if resetError == nil { dismiss() }
          }
        }
      } message: {
        Text(
          "Blurt will stop dictation, sign you out, and remove your API key. You’ll review Dictation Privacy again.\n\n"
            + "All saved dictations and voice notes will stay in your Library. "
            + "Your settings, statistics, and device permissions won’t change."
        )
      }
      if let resetError { FieldWarning(message: resetError) }
      Button("Reset Statistics", role: .destructive) { confirmsStatsReset = true }
        .confirmationDialog("Reset statistics?", isPresented: $confirmsStatsReset, titleVisibility: .visible) {
          Button("Reset", role: .destructive) { DictationStats.reset() }
        } message: {
          Text("All totals will return to zero. You’ll keep your saved dictations.")
        }
    } header: {
      Text("Data").foregroundStyle(Color.primary)
    } footer: {
      Text("Statistics stay on this device.")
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
    _enhancedTranscripts = AppStorage(setting: .enhancedTranscripts)
    let store = coordinator.store
    _autoDictate = AppStorage(wrappedValue: false, BlurtShared.Key.autoDictate, store: store.defaults)
    _windowMinutes = AppStorage(
      wrappedValue: SharedStore.defaultWindowMinutes, BlurtShared.Key.windowMinutes, store: store.defaults
    )
    _airPodsMic = AppStorage(wrappedValue: false, BlurtShared.Key.airPodsMic, store: store.defaults)
  }
}
