import Testing

@testable import BlurtAssemblyAI
@testable import BlurtEngine

/// A refused key is remembered (#562): the press after a refusal is turned away
/// before it records, so the user doesn't lose a second utterance to a key
/// already known to be bad, and a key change lets presses record again.
/// Composed as the hosts compose it: the key model's readiness check and its
/// rejection recorder beside `KeyRejectionReporter`.
@Suite("DictationSession refused key", .timeLimit(.minutes(1)))
@MainActor
struct DictationSessionRefusedKeyTests {
  @Test("a refused press, then one turned away up front, then a key change, then one that records")
  func refusalIsRememberedUntilTheKeyChanges() async {
    let store = InMemoryAPIKeyStore()
    let model = APIKeyModel(keyStore: store) { _ in .valid }
    model.save("refused-key")
    let stt = StubTranscriber(mode: .throwError(TranscriberError.credentialRejected))
    let mic = StubMicCapture()
    let injector = StubInjector()
    let session = makeSession(
      transcriber: KeyRejectionReporter(stt, onRejected: model.rejectionRecorder()),
      mic: mic,
      injector: injector,
      readinessCheck: model.readinessCheck()
    )

    // The service refuses the key: this utterance is lost, as before.
    await session.dictate()
    #expect(await session.phase == .failed(.apiKeyRejected))
    #expect(await mic.startCalls == 1)

    // The next press is refused before the mic starts.
    await session.press()
    #expect(await session.phase == .failed(.apiKeyRejected))
    #expect(await mic.startCalls == 1)

    // The user pastes a working key; the next press records and pastes.
    model.save("working-key")
    await stt.answer(.transcript("Hello."))
    await session.dictate()
    #expect(await mic.startCalls == 2)
    #expect(await session.phase == .pasted)
    #expect(await injector.inserted == ["Hello."])
  }
}
