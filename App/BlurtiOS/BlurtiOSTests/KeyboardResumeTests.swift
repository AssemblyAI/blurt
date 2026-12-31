import BlurtEngine
import Foundation
import Testing

@testable import BlurtiOSCore

/// A dictation cut off by the screen lock or an app switch, and carried on
/// when the user is back in its field.
@MainActor
@Suite("Resuming a dictation")
struct KeyboardResumeTests {
  /// The recording rig over a real queue directory, as the keyboard has.
  struct Rig {
    let base: KeyboardRecordingTests.Rig
    let queue = URL.temporaryDirectory.appending(path: UUID().uuidString)

    var model: KeyboardModel { base.model }
    var field: FakeProxy { base.field }
    var queued: [KeyboardResult] { KeyboardResult.pending(in: queue).map(\.1) }
    var queuedTexts: [String] { queued.map(\.entry.text) }
    var paused: PausedDictation? { base.store.read(PausedDictation.self, forKey: PausedDictation.key) }

    init(waitTimeout: Duration = .seconds(5)) {
      let store = SharedStore.scratch()
      let registry = LeftRecordingRegistry(waitTimeout: waitTimeout)
      base = KeyboardRecordingTests.Rig(store: store, leftRecordings: registry)
      configureQueue(on: base.model)
      say("First part.")
    }

    func configureQueue(on target: KeyboardModel) {
      let directory = queue
      target.saveKeyboardResult = { $0.enqueue(in: directory) }
      target.queuedKeyboardResult = { KeyboardResult.queued($0, in: directory) }
      target.discardKeyboardResult = { KeyboardResult.discard($0, in: directory) }
    }

    func say(_ text: String, on target: KeyboardModel? = nil) {
      (target ?? model).makeTranscriber = { StubTranscriber(text: text) }
    }

    /// Creates a brand-new `KeyboardModel` over the same App Group store,
    /// `LeftRecordingRegistry`, queue directory and field — matching what UIKit
    /// does when it tears down and recreates `KeyboardViewController` on unlock.
    func nextController(
      rotatingDocument: Bool = true,
      recorder: KeyboardRecordingTests.Recorder = KeyboardRecordingTests.Recorder()
    ) -> (model: KeyboardModel, recorder: KeyboardRecordingTests.Recorder) {
      if rotatingDocument {
        field.documentIdentifier = UUID()
      }
      let next = KeyboardModel(store: base.store, leftRecordings: base.model.leftRecordings)
      next.hasFullAccess = true
      next.proxyOverride = field
      next.makeRecorder = { recorder }
      next.makeTranscriber = model.makeTranscriber
      configureQueue(on: next)
      next.appeared()
      return (next, recorder)
    }

    /// Dictates `First part.` and locks the phone mid-recording.
    func lockWhileDictating(rotateDocument: Bool = false) async {
      model.tapMic()
      base.recorder.speak()
      model.hostLeaving()
      #expect(await until { queuedTexts == ["First part."] })
      if rotateDocument {
        field.documentIdentifier = UUID()
      }
    }

    func comeBack() {
      model.appeared()
      model.resumeDictation()
    }

    func finish() async {
      model.tapMic()
      #expect(await until { model.isSettled })
    }

    func resumeAndFinish(saying text: String, rotatingDocument: Bool = true) async -> KeyboardModel {
      let (recreated, recorder) = nextController(rotatingDocument: rotatingDocument)
      say(text, on: recreated)
      recreated.resumeDictation()
      #expect(recreated.voiceState.phase == .connecting)
      recorder.speak()
      recreated.tapMic()
      #expect(await until { recreated.isSettled })
      return recreated
    }
  }

  /// Locks with the part before still transcribing, until `gate` finishes.
  func lockWithSlowTranscript(_ text: String, in rig: Rig) -> AsyncStream<String>.Continuation {
    let (script, gate) = AsyncStream.makeStream(of: String.self)
    rig.model.makeTranscriber = { StubTranscriber(text: text, script: script) }
    rig.comeBack()
    if rig.model.isSettled { rig.model.tapMic() }
    rig.base.recorder.speak()
    rig.model.hostLeaving()
    return gate
  }

  @Test("coming back to the field listens again, and the checkmark inserts both parts as one dictation")
  func joinsBothParts() async throws {
    let rig = Rig()
    await rig.lockWhileDictating()
    #expect(rig.field.before == "Hello")
    rig.say("Second part.")
    rig.comeBack()
    #expect(rig.model.voiceState.phase == .connecting)
    #expect(rig.paused == nil)
    rig.base.recorder.speak()
    let since = try #require(rig.model.recordingSince)
    #expect(Date().timeIntervalSince(since) >= 0.5)
    await rig.finish()
    #expect(rig.field.before == "Hello First part. Second part.")
    #expect(rig.queuedTexts == ["First part. Second part."])
    #expect(rig.queued.first?.duration == 1)
    #expect(rig.model.statusLine == nil)
    rig.model.undoDictation()
    #expect(rig.field.before == "Hello")
  }

  @Test("the words before the lock are inserted when the microphone won't start again")
  func microphoneRefused() async {
    let rig = Rig()
    await rig.lockWhileDictating()
    rig.comeBack()
    rig.base.recorder.failure?()
    #expect(rig.field.before == "Hello First part.")
    #expect(rig.model.statusLine == KeyboardRecording.unavailableMessage)
    #expect(rig.queuedTexts == ["First part."])
  }

  @Test("finishing without another word inserts what was said before the lock")
  func nothingMoreToSay() async {
    let rig = Rig()
    await rig.lockWhileDictating()
    rig.comeBack()
    rig.base.recorder.receive?(Data(repeating: 1, count: 2), 0)
    await rig.finish()
    #expect(rig.field.before == "Hello First part.")
    #expect(rig.model.statusLine == nil)
  }

  @Test("Cancel drops the part from before the lock too")
  func cancelled() async {
    let rig = Rig()
    await rig.lockWhileDictating()
    rig.comeBack()
    rig.base.recorder.speak()
    rig.model.cancel()
    #expect(rig.queued.isEmpty)
    rig.comeBack()
    #expect(rig.model.isSettled)
    #expect(rig.field.before == "Hello")
  }

  @Test("resuming ends exactly at the time limit, and never for a clock set back")
  func timeLimit() {
    let start = Date(timeIntervalSince1970: 1_750_000_000)
    let paused = PausedDictation(parts: [UUID()], document: UUID(), date: start, duration: 1)
    #expect(paused.canResume(at: start))
    #expect(paused.canResume(at: start.addingTimeInterval(PausedDictation.window)))
    #expect(!paused.canResume(at: start.addingTimeInterval(PausedDictation.window + 1)))
    #expect(!paused.canResume(at: start.addingTimeInterval(-1)))
  }

  @Test("a finished dictation, a voice note and an empty recording are never resumed")
  func nothingToResume() {
    let finished = Rig()
    finished.model.tapMic()
    finished.base.recorder.speak()
    finished.model.tapMic()
    finished.model.hostLeaving()
    #expect(finished.paused == nil)

    let note = Rig()
    note.field.textContentType = .blurtVoiceNote
    note.model.tapMic()
    note.base.recorder.speak()
    note.model.hostLeaving()
    #expect(note.paused == nil)

    let empty = Rig()
    empty.model.tapMic()
    empty.model.hostLeaving()
    #expect(empty.paused == nil)
  }

  @Test("a lock that takes the microphone first still resumes")
  func microphoneLostBeforeLock() {
    let rig = Rig()
    rig.model.tapMic()
    rig.base.recorder.speak()
    rig.base.recorder.failure?()
    rig.model.hostLeaving()
    #expect(rig.paused != nil)
    rig.comeBack()
    #expect(rig.model.voiceState.phase == .connecting)
    rig.model.cancel()
  }

  @Test("typing on the keyboard after a lock clears the paused dictation")
  func typingClearsPausedDictation() async {
    let rig = Rig()
    await rig.lockWhileDictating(rotateDocument: true)
    #expect(rig.paused != nil)
    rig.model.appeared()
    rig.model.hostEdited()
    #expect(rig.paused == nil)
    rig.model.resumeDictation()
    #expect(rig.model.isSettled)
  }

  @Test("a new press starts a new dictation, leaving the first part in the Library")
  func newPress() async {
    let rig = Rig()
    await rig.lockWhileDictating()
    rig.model.appeared()
    rig.say("Something else.")
    rig.model.tapMic()
    #expect(rig.paused == nil)
    rig.base.recorder.speak()
    await rig.finish()
    #expect(rig.field.before == "Hello Something else.")
    #expect(Set(rig.queuedTexts) == ["First part.", "Something else."])
  }

  @Test("words the app imported in between are kept there, and the rest gets an entry of its own")
  func importedInBetween() async throws {
    let rig = Rig()
    await rig.lockWhileDictating()
    let first = try #require(rig.queued.first)
    KeyboardResult.discard(first.entry.id, in: rig.queue)
    rig.say("Second part.")
    rig.comeBack()
    rig.base.recorder.speak()
    await rig.finish()
    #expect(rig.field.before == "Hello Second part.")
    #expect(rig.model.statusLine == "Earlier words missing. Check Library.")
    let second = try #require(rig.queued.first)
    #expect(second.entry.text == "Second part.")
    #expect(second.entry.id != first.entry.id)
  }
}
