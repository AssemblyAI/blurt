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
    let refusal = TranscriberError.credentialRejected(CredentialFingerprint("refused-key"))
    let stt = StubTranscriber(mode: .throwError(refusal))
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

  @Test("a key saved while a dictation on the old one was in flight isn't refused in its place")
  func keySavedMidDictationStaysTrusted() async {
    let store = InMemoryAPIKeyStore()
    let model = APIKeyModel(keyStore: store) { _ in .valid }
    // The request went out on key A; key B is saved before A's refusal lands.
    model.save("key-b")
    let refusal = TranscriberError.credentialRejected(CredentialFingerprint("key-a"))
    let stt = StubTranscriber(mode: .throwError(refusal))
    let mic = StubMicCapture()
    let session = makeSession(
      transcriber: KeyRejectionReporter(stt, onRejected: model.rejectionRecorder()),
      mic: mic,
      injector: StubInjector(),
      readinessCheck: model.readinessCheck()
    )

    // That dictation is still lost to A's refusal…
    await session.dictate()
    #expect(await session.phase == .failed(.apiKeyRejected))

    // …but the next press records on B rather than being turned away (#592).
    await stt.answer(.transcript("Hello."))
    await session.dictate()
    #expect(await mic.startCalls == 2)
    #expect(await session.phase == .pasted)
  }
}
