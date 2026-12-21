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
  var keyboardSetup: KeyboardSetup
  private(set) var lexiconNameCount = 0
  var pendingTermPack: TermPack?
  var termPackError: TermPack.ReadError?

  @ObservationIgnored private var lexiconObserver: DarwinObserver?
  @ObservationIgnored private var renewal: Task<Void, Never>?

  var connected: Bool { apiKey.hasAPIKey && !apiKey.isKeyRejected }

  var setupComplete: Bool {
    connected
      && SetupProgress.complete(
        consented: AIConsent.isGranted(in: defaults),
        microphoneGranted: AVAudioApplication.shared.recordPermission == .granted,
        keyboard: keyboardSetup
      )
  }

  init(
    store: SharedStore,
    defaults: UserDefaults,
    apiKey: APIKeyModel,
    history: TranscriptStore? = nil,
    sharesKeyboardAccess: Bool = false,
    account: AssemblyAIAccount? = nil
  ) {
    self.store = store
    self.defaults = defaults
    self.sharesKeyboardAccess = sharesKeyboardAccess
    self.apiKey = apiKey
    self.account = account ?? AssemblyAIAccount(configuration: nil, apiKey: apiKey, store: .inMemory())
    keyboardSetup = KeyboardRegistration().setup
    sounds = DictationSounds(defaults: defaults)
    library = DictationLibrary(store: history)
  }

  func start() async {
    guard renewal == nil else {
      return
    }
    renewal = Task { [account] in await account.runRenewal() }
    lexiconObserver = store.observe(BlurtShared.Signal.lexicon) { [weak self] in
      Task { @MainActor in self?.reloadLexicon() }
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

  deinit {
    renewal?.cancel()
  }
}
