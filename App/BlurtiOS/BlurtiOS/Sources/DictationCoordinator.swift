import AVFoundation
import BlurtAssemblyAI
import BlurtEngine
import BlurtiOSCore
import Foundation
import Observation

/// The app manages setup and imports finished keyboard dictations into the Library.
@MainActor
@Observable
final class DictationCoordinator {
  let apiKey: APIKeyModel
  let account: AssemblyAIAccount
  let store: SharedStore
  let sharesKeyboardAccess: Bool
  let defaults: UserDefaults
  let library: DictationLibrary
  let sounds: DictationSounds
  var microphoneAccess: SetupProgress.MicrophoneAccess
  var keyboardSetup: KeyboardSetup
  private(set) var lexiconNameCount = 0
  var pendingTermPack: TermPack?
  var termPackError: TermPack.ReadError?

  @ObservationIgnored private let readMicrophoneAccess: @MainActor () -> SetupProgress.MicrophoneAccess
  @ObservationIgnored private let readKeyboardSetup: @MainActor () -> KeyboardSetup
  @ObservationIgnored private var lexiconObserver: DarwinObserver?
  @ObservationIgnored private var preferencesObserver: AnyObject?
  @ObservationIgnored private var renewal: Task<Void, Never>?

  var connected: Bool { apiKey.hasAPIKey && !apiKey.isKeyRejected }

  var setupComplete: Bool {
    connected
      && SetupProgress.complete(
        consented: AIConsent.isGranted(in: defaults),
        microphone: microphoneAccess,
        keyboard: keyboardSetup
      )
  }

  init(
    store: SharedStore,
    defaults: UserDefaults,
    apiKey: APIKeyModel,
    history: TranscriptStore? = nil,
    sharesKeyboardAccess: Bool = false,
    account: AssemblyAIAccount? = nil,
    readMicrophoneAccess: @escaping @MainActor () -> SetupProgress.MicrophoneAccess =
      DictationCoordinator.systemMicrophoneAccess,
    readKeyboardSetup: @escaping @MainActor () -> KeyboardSetup = { KeyboardRegistration().setup }
  ) {
    self.store = store
    self.defaults = defaults
    self.sharesKeyboardAccess = sharesKeyboardAccess
    self.apiKey = apiKey
    self.account = account ?? AssemblyAIAccount(configuration: nil, apiKey: apiKey, store: .inMemory())
    self.readMicrophoneAccess = readMicrophoneAccess
    self.readKeyboardSetup = readKeyboardSetup
    microphoneAccess = readMicrophoneAccess()
    keyboardSetup = readKeyboardSetup()
    sounds = DictationSounds(defaults: defaults)
    library = DictationLibrary(store: history)
  }

  private static func systemMicrophoneAccess() -> SetupProgress.MicrophoneAccess {
    switch AVAudioApplication.shared.recordPermission {
    case .granted:
      .granted

    case .denied:
      .denied

    case .undetermined:
      .undetermined

    @unknown default:
      .undetermined
    }
  }

  func refreshSetup() {
    microphoneAccess = readMicrophoneAccess()
    keyboardSetup = readKeyboardSetup()
    apiKey.refreshStatus()
    account.refreshStatus()
    publishKeyboardAccess()
  }

  func start() async {
    guard renewal == nil else {
      return
    }
    renewal = Task { [account] in await account.runRenewal() }
    lexiconObserver = store.observe(BlurtShared.Signal.lexicon) { [weak self] in
      Task { @MainActor in self?.reloadLexicon() }
    }
    preferencesObserver = NotificationCenter.default.addObserver(
      forName: UserDefaults.didChangeNotification,
      object: defaults,
      queue: nil
    ) { [weak self] _ in
      Task { @MainActor in self?.syncKeyboardPreferences() }
    }
    reloadLexicon()
    await library.open()
    await importKeyboardResults()
  }

  func importKeyboardResults() async {
    if sharesKeyboardAccess {
      await library.importKeyboardResults(from: KeyboardResult.directory, defaults: defaults)
    }
  }

  private func reloadLexicon() {
    lexiconNameCount = store.dictationLexicon.nameCount
  }

  func handle(_ url: URL) {
    guard TermPack.looksLikePack(url) else {
      return
    }
    do {
      pendingTermPack = try TermPack.from(url)
    } catch {
      termPackError = error
    }
  }

  private func syncKeyboardPreferences() {
    if sharesKeyboardAccess {
      store.publishKeyboardPreferences(defaults: defaults)
    }
  }

  isolated deinit {
    if let preferencesObserver {
      NotificationCenter.default.removeObserver(preferencesObserver)
    }
    renewal?.cancel()
  }
}
