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

  private func makeCoordinator(savedKey: String?) -> DictationCoordinator {
    let rig = WindowRig(store: store)
    let keyStore = InMemoryAPIKeyStore()
    keyStore.save(savedKey)
    let coordinator = DictationCoordinator(
      window: rig.window,
      defaults: freshDefaults(),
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
