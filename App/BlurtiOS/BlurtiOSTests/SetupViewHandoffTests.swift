import BlurtEngine
import Foundation
import Testing

@testable import BlurtiOS
@testable import BlurtiOSCore

@Suite("Setup view URL and consent handoff", .serialized)
@MainActor
struct SetupViewHandoffTests {
  @MainActor
  private final class Permissions {
    var microphone: SetupProgress.MicrophoneAccess = .undetermined
    var keyboard: KeyboardSetup = .missing
  }

  private let store = SharedStore.scratch()

  private func makeCoordinator(savedKey: String?) -> DictationCoordinator {
    let keyStore = InMemoryAPIKeyStore()
    keyStore.save(savedKey)
    return DictationCoordinator(
      store: store,
      defaults: freshDefaults(),
      apiKey: APIKeyModel(keyStore: keyStore) { _ in .unreachable }
    )
  }

  @Test("Opening the app or an obsolete start link cannot grant keyboard consent")
  func explicitConsent() async throws {
    let coordinator = makeCoordinator(savedKey: "test-key")
    await coordinator.start()
    coordinator.handle(try #require(URL(string: "blurt://start")))
    #expect(!AIConsent.isGranted(in: coordinator.defaults))
    #expect(!coordinator.setupComplete)
    #expect(coordinator.pendingTermPack == nil)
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

  @Test("refreshSetup tracks microphone denial, grant and keyboard readiness together")
  func refreshSetupTracksLivePermissions() {
    let keyStore = InMemoryAPIKeyStore()
    keyStore.save("test-key")
    let permissions = Permissions()
    let coordinator = DictationCoordinator(
      store: store,
      defaults: freshDefaults(),
      apiKey: APIKeyModel(keyStore: keyStore) { _ in .valid },
      readMicrophoneAccess: { permissions.microphone },
      readKeyboardSetup: { permissions.keyboard }
    )
    #expect(coordinator.microphoneAccess == .undetermined)
    #expect(coordinator.keyboardSetup == .missing)
    #expect(!coordinator.setupComplete)

    coordinator.grantKeyboardConsent()
    permissions.microphone = .denied
    coordinator.refreshSetup()
    #expect(coordinator.microphoneAccess == .denied)
    #expect(!coordinator.setupComplete)

    permissions.microphone = .granted
    permissions.keyboard = .ready
    coordinator.refreshSetup()
    #expect(coordinator.microphoneAccess == .granted)
    #expect(coordinator.keyboardSetup == .ready)
    #expect(coordinator.setupComplete)
  }
}
