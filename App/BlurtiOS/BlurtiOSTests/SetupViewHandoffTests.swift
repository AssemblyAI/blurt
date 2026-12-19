import BlurtEngine
import Foundation
import Testing
import UIKit

@testable import BlurtiOS
@testable import BlurtiOSCore

/// Deep links, consent prompts, key-term imports, and `sceneLeft()` while
/// `RootView` is still rendering `SetupView` before "Start dictating" runs.
@Suite("Setup view URL and consent handoff", .serialized)
@MainActor
struct SetupViewHandoffTests {
  private static let messages = "com.apple.MobileSMS"

  private let store = SharedStore.scratch()

  private func makeCoordinator(
    savedKey: String?, keyStore: any APIKeyGateway = InMemoryAPIKeyStore(), history: TranscriptStore? = nil
  ) -> DictationCoordinator {
    let rig = WindowRig(store: store)
    keyStore.save(savedKey)
    let coordinator = DictationCoordinator(
      window: rig.window,
      defaults: freshDefaults(),
      history: history,
      apiKey: APIKeyModel(keyStore: keyStore) { _ in .unreachable },
      transcriber: StubTranscriber(text: "hello"),
      clock: rig.clock,
      appState: { UIApplication.State.background },
      hostReturner: { _ in true }
    )
    coordinator.start()
    return coordinator
  }

  @Test("a keyboard start hop before finishing setup raises consent and records return host")
  func keyboardStartWhileInSetupRaisesConsent() async {
    let coordinator = makeCoordinator(savedKey: "test-key")
    #expect(SetupProgress.needsSetup(hasKey: coordinator.apiKey.hasAPIKey, isSetUp: false, finished: false))
    #expect(!AIConsent.isGranted(in: freshDefaults()))

    coordinator.handle(store.keyboardStartURL(reason: .sessionOff, host: Self.messages))
    #expect(await until { coordinator.needsConsent })
    #expect(!coordinator.needsKey)
    #expect(coordinator.startedFromKeyboard)
    #expect(coordinator.returnHost == Self.messages)

    coordinator.sceneLeft()
    #expect(!coordinator.startedFromKeyboard)
    #expect(coordinator.returnHost == nil)
  }

  @Test("a full-access setup hop and background departure clear setup hop hints")
  func setupHopAndSceneLeftClearsFlags() {
    let coordinator = makeCoordinator(savedKey: "test-key")
    coordinator.keyboardSetup = .ready
    #expect(SetupProgress.needsSetup(hasKey: coordinator.apiKey.hasAPIKey, isSetUp: false, finished: false))

    coordinator.handle(BlurtShared.setupURL(need: BlurtShared.fullAccessNeed))
    #expect(coordinator.needsFullAccess)
    #expect(coordinator.keyboardStatus == .needsFullAccess)
    #expect(!coordinator.homeStatus(microphoneGranted: true).isSetUp)

    coordinator.sceneLeft()
    #expect(!coordinator.needsFullAccess)
    #expect(coordinator.keyboardStatus == .ready)
  }

  @Test("reset disconnects, clears setup and consent, and keeps the user's words and preferences")
  func resetSetup() async {
    let coordinator = makeCoordinator(savedKey: "test-key")
    let defaults = coordinator.defaults
    coordinator.grantKeyboardConsent()
    defaults.set(true, forKey: SetupProgress.finishedKey)
    store.keyTerms = ["Blurt"]
    store.windowMinutes = 15
    coordinator.handle(BlurtShared.setupURL(need: BlurtShared.fullAccessNeed))
    #expect(await coordinator.resetSetup() == nil)
    #expect(!coordinator.connected && coordinator.apiKey.current == nil)
    #expect(!AIConsent.isGranted(in: defaults))
    #expect(!defaults.bool(forKey: SetupProgress.finishedKey))
    #expect(!coordinator.window.isOn && !coordinator.needsFullAccess)
    #expect(SessionAutoStart.isTurnedOff(in: defaults))
    #expect(store.keyTerms == ["Blurt"] && store.windowMinutes == 15)
  }

  @Test("reset keeps saved dictations and voice notes in the Library and on disk")
  func resetKeepsLibrary() async throws {
    let folder = URL.temporaryDirectory.appending(path: UUID().uuidString)
    defer { try? FileManager.default.removeItem(at: folder) }
    let history = TranscriptStore(url: folder.appending(path: "history.json"))
    let original = SavedTranscript(kind: .dictation, date: Date(timeIntervalSince1970: 123), text: "A dictation")
    try history.save([original])
    let coordinator = makeCoordinator(savedKey: "test-key", history: history)
    let library = coordinator.library
    #expect(await until { library.entries == [original] })
    library.saveNote("A voice note")
    await library.flush()
    let entries = library.entries
    let saved = history.load()
    #expect(saved.map(\.text) == ["A voice note", "A dictation"])
    #expect(entries.map(\.id) == saved.map(\.id))
    #expect(await coordinator.resetSetup() == nil)
    await library.flush()
    #expect(library.entries == entries)
    #expect(history.load() == saved)
  }

  @Test("a key that could not be removed leaves consent and completion intact")
  func resetFailure() async {
    nonisolated struct LockedStore: APIKeyGateway {
      let current: String? = "test-key"

      func save(_: String?) -> Bool { false }
    }
    let coordinator = makeCoordinator(savedKey: "test-key", keyStore: LockedStore())
    coordinator.grantKeyboardConsent()
    coordinator.defaults.set(true, forKey: SetupProgress.finishedKey)
    #expect(await coordinator.resetSetup() != nil)
    #expect(coordinator.connected)
    #expect(AIConsent.isGranted(in: coordinator.defaults))
    #expect(coordinator.defaults.bool(forKey: SetupProgress.finishedKey))
  }

  @Test("valid and invalid term-pack URLs update sheet and alert state during setup")
  func termPackURLsUpdateCoordinatorState() throws {
    let coordinator = makeCoordinator(savedKey: nil)
    #expect(SetupProgress.needsSetup(hasKey: coordinator.apiKey.hasAPIKey, isSetUp: false, finished: false))

    let valid = try #require(URL(string: "blurt://terms?add=Blurt,Swift&name=Team&from=Alex"))
    coordinator.handle(valid)
    #expect(coordinator.pendingTermPack?.terms == ["Blurt", "Swift"])
    #expect(coordinator.termPackError == nil)

    let invalid = try #require(URL(string: "blurt://terms?add="))
    coordinator.handle(invalid)
    #expect(coordinator.termPackError == .invalid)
  }
}
