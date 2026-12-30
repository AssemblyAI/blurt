import BlurtEngine
import Foundation
import Testing
import UIKit

@testable import BlurtiOSCore

/// A dictation cut off by the screen lock or an app switch, and carried on
/// when the user is back in its field.
@MainActor
@Suite("Resuming a dictation")
struct KeyboardResumeTests {
  /// The recording rig over a real queue directory, as the keyboard has.
  private struct Rig {
    let base = KeyboardRecordingTests.Rig()
    let queue = URL.temporaryDirectory.appending(path: UUID().uuidString)

    var model: KeyboardModel { base.model }
    var field: FakeProxy { base.field }
    var queued: [KeyboardResult] { KeyboardResult.pending(in: queue).map(\.1) }
    var queuedTexts: [String] { queued.map(\.entry.text) }
    var paused: PausedDictation? { base.store.read(PausedDictation.self, forKey: PausedDictation.key) }

    init() {
      let directory = queue
      model.saveKeyboardResult = { $0.enqueue(in: directory) }
      model.queuedKeyboardResult = { KeyboardResult.queued($0, in: directory) }
      model.discardKeyboardResult = { KeyboardResult.discard($0, in: directory) }
      say("First part.")
    }

    func say(_ text: String) {
      model.makeTranscriber = { StubTranscriber(text: text) }
    }

    /// Dictates `First part.` and locks the phone mid-recording.
    func lockWhileDictating() async {
      model.tapMic()
      base.recorder.speak()
      model.hostLeaving()
      #expect(await until { queuedTexts == ["First part."] })
    }

    func comeBack() {
      model.appeared()
      model.resumeDictation()
    }

    func finish() async {
      model.tapMic()
      #expect(await until { model.isSettled })
    }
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

  @Test("a second lock keeps everything said so far in one dictation")
  func lockedTwice() async {
    let rig = Rig()
    await rig.lockWhileDictating()
    rig.say("Second part.")
    rig.comeBack()
    rig.base.recorder.speak()
    rig.model.hostLeaving()
    #expect(await until { Set(rig.queuedTexts) == ["First part.", "Second part."] })
    #expect(rig.paused?.duration == 1)
    // Locked again before a word was said.
    rig.comeBack()
    rig.model.hostLeaving()
    #expect(rig.paused != nil)
    rig.say("Third part.")
    rig.comeBack()
    rig.base.recorder.speak()
    await rig.finish()
    #expect(rig.field.before == "Hello First part. Second part. Third part.")
    #expect(rig.queuedTexts == ["First part. Second part. Third part."])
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

  @Test("another field, a password field and an old dictation never turn the microphone on")
  func staysOff() async throws {
    let rig = Rig()
    await rig.lockWhileDictating()
    let original = rig.field.documentIdentifier
    rig.field.documentIdentifier = UUID()
    rig.comeBack()
    #expect(rig.model.isSettled)
    rig.field.documentIdentifier = original
    let paused = try #require(rig.paused)
    let past = Date(timeIntervalSinceNow: -PausedDictation.window - 1)
    let old = PausedDictation(parts: paused.parts, document: original, date: past, duration: 1)
    rig.base.store.write(old, forKey: PausedDictation.key)
    rig.comeBack()
    #expect(rig.model.isSettled)
    #expect(rig.paused == nil)
    rig.base.store.write(paused, forKey: PausedDictation.key)
    rig.field.isSecureTextEntry = true
    rig.comeBack()
    #expect(rig.model.isSettled)
    #expect(rig.queuedTexts == ["First part."])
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

  /// Locks with the part before still transcribing, until `gate` finishes.
  private func lockWithSlowTranscript(_ text: String, in rig: Rig) -> AsyncStream<String>.Continuation {
    let (script, gate) = AsyncStream.makeStream(of: String.self)
    rig.model.makeTranscriber = { StubTranscriber(text: text, script: script) }
    rig.comeBack()
    if rig.model.isSettled { rig.model.tapMic() }
    rig.base.recorder.speak()
    rig.model.hostLeaving()
    return gate
  }

  @Test("Cancel also drops a part that is still being transcribed")
  func cancelledWhileTranscribing() async {
    let rig = Rig()
    let gate = lockWithSlowTranscript("First part.", in: rig)
    rig.comeBack()
    #expect(rig.model.leftRecordings.count == 1)
    rig.model.cancel()
    #expect(rig.model.leftRecordings.isEmpty)
    gate.finish()
    for _ in 0..<20 { await Task.yield() }
    #expect(rig.queued.isEmpty)
    #expect(rig.model.statusLine == nil)
  }

  @Test("a middle part that finishes last is reported missing and saved on its own")
  func middlePartFinishesLast() async {
    let rig = Rig()
    await rig.lockWhileDictating()
    let gate = lockWithSlowTranscript("Second part.", in: rig)
    rig.say("Third part.")
    rig.comeBack()
    rig.base.recorder.speak()
    await rig.finish()
    #expect(rig.field.before == "Hello First part. Third part.")
    #expect(rig.model.statusLine == "Earlier words missing. Check Library.")
    gate.finish()
    #expect(await until { rig.queued.count == 2 })
    #expect(Set(rig.queuedTexts) == ["First part. Third part.", "Second part."])
    #expect(rig.model.leftRecordings.isEmpty)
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
