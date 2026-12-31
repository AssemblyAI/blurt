import Foundation
import Testing
import UIKit

@testable import BlurtiOSCore

extension KeyboardResumeTests {
  @Test("resuming works when UIKit rotates documentIdentifier after a screen lock in the same field")
  func resumesWhenDocumentIdentifierRotatesAfterLock() async {
    let rig = Rig()
    await rig.lockWhileDictating(rotateDocument: true)
    _ = await rig.resumeAndFinish(saying: "Second part.", rotatingDocument: false)
    #expect(rig.paused == nil)
    #expect(rig.field.before == "Hello First part. Second part.")
    #expect(rig.queuedTexts == ["First part. Second part."])
  }

  @Test("resuming works in an empty field when UIKit rotates documentIdentifier after a screen lock")
  func resumesInEmptyFieldAfterLock() async {
    let rig = Rig()
    rig.field.before = ""
    await rig.lockWhileDictating(rotateDocument: true)
    _ = await rig.resumeAndFinish(saying: "Second part.", rotatingDocument: false)
    #expect(rig.field.before == "First part. Second part.")
    #expect(rig.queuedTexts == ["First part. Second part."])
  }

  @Test("viewWillDisappear disconnecting before host backgrounding still resumes when documentIdentifier rotates")
  func leaveWithoutHostLeavingStillResumesAfterRotation() async {
    let rig = Rig()
    rig.model.tapMic()
    rig.base.recorder.speak()
    // Mirrors real iOS: UIKit calls viewWillDisappear and disconnects the
    // controller before NSExtensionHostDidEnterBackground is ever delivered.
    rig.model.leave()
    #expect(await until { rig.queuedTexts == ["First part."] })

    _ = await rig.resumeAndFinish(saying: "Second part.")
    #expect(rig.field.before == "Hello First part. Second part.")
  }

  @Test("paused dictation never writes the host field's plaintext to App Group defaults")
  func fingerprintDoesNotPersistPlaintext() async throws {
    let rig = Rig()
    let beforeText = "Private draft paragraph before cursor"
    let afterText = "Remaining draft text after cursor"
    rig.field.before = beforeText
    rig.field.after = afterText
    await rig.lockWhileDictating()
    let raw = try #require(rig.base.store.defaults.data(forKey: PausedDictation.key))
    let serialized = try #require(String(data: raw, encoding: .utf8))
    #expect(!serialized.contains(beforeText))
    #expect(!serialized.contains(afterText))
  }

  @Test("a second lock keeps everything said so far in one dictation across recreated controllers")
  func lockedTwice() async {
    let rig = Rig()
    await rig.lockWhileDictating(rotateDocument: true)

    let (second, secondRecorder) = rig.nextController(rotatingDocument: false)
    rig.say("Second part.", on: second)
    second.resumeDictation()
    secondRecorder.speak()
    second.hostLeaving()
    #expect(await until { Set(rig.queuedTexts) == ["First part.", "Second part."] })
    #expect(rig.paused?.duration == 1)

    // Locked again before a word was said.
    let (empty, _) = rig.nextController(rotatingDocument: true)
    empty.resumeDictation()
    empty.hostLeaving()
    #expect(rig.paused != nil)

    _ = await rig.resumeAndFinish(saying: "Third part.")
    #expect(rig.field.before == "Hello First part. Second part. Third part.")
    #expect(rig.queuedTexts == ["First part. Second part. Third part."])
  }

  @Test("different text, different field traits, voice note, password field and old dictation never resume")
  func staysOff() async throws {
    let rig = Rig()
    await rig.lockWhileDictating(rotateDocument: true)
    rig.field.before = "Another note"
    rig.comeBack()
    #expect(rig.model.isSettled)

    rig.field.before = "Hello"
    rig.field.keyboardType = .URL
    rig.comeBack()
    #expect(rig.model.isSettled)
    rig.field.keyboardType = .default
    rig.field.returnKeyType = .search
    rig.comeBack()
    #expect(rig.model.isSettled)
    rig.field.returnKeyType = .default

    rig.field.textContentType = .blurtVoiceNote
    rig.comeBack()
    #expect(rig.model.isSettled)
    rig.field.textContentType = nil

    let paused = try #require(rig.paused)
    let past = Date(timeIntervalSinceNow: -PausedDictation.window - 1)
    let old = PausedDictation(
      parts: paused.parts,
      document: rig.field.documentIdentifier,
      date: past,
      duration: 1,
      fingerprint: paused.fingerprint
    )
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

  @Test("Cancel on a recreated controller also drops a part still being transcribed by the old controller")
  func cancelledWhileTranscribingAcrossControllers() async {
    let rig = Rig()
    let gate = lockWithSlowTranscript("First part.", in: rig)
    let (recreated, _) = rig.nextController(rotatingDocument: true)
    recreated.resumeDictation()
    #expect(recreated.leftRecordings.count == 1)
    recreated.cancel()
    #expect(recreated.leftRecordings.isEmpty)
    gate.finish()
    for _ in 0..<20 { await Task.yield() }
    #expect(rig.queued.isEmpty)
    #expect(recreated.statusLine == nil)
  }

  @Test("finishing on a recreated controller waits for an in-flight earlier part and joins both cleanly")
  func awaitsInFlightEarlierPartAcrossControllers() async {
    let rig = Rig()
    let gate = lockWithSlowTranscript("First part.", in: rig)
    let (recreated, recorder) = rig.nextController(rotatingDocument: true)
    rig.say("Second part.", on: recreated)
    recreated.resumeDictation()
    recorder.speak()
    recreated.tapMic()
    #expect(await until { recreated.pendingDelivery != nil })
    #expect(recreated.voiceState.phase == .processing)
    gate.finish()
    #expect(await until { recreated.isSettled })
    #expect(rig.field.before == "Hello First part. Second part.")
    #expect(rig.queuedTexts == ["First part. Second part."])
    #expect(recreated.statusLine == nil)
  }

  @Test("a second lock while awaiting an in-flight earlier part preserves both parts for the next resume")
  func lockedWhileAwaitingEarlierPart() async {
    let rig = Rig()
    let gate = lockWithSlowTranscript("First part.", in: rig)
    let (second, secondRecorder) = rig.nextController(rotatingDocument: true)
    rig.say("Second part.", on: second)
    second.resumeDictation()
    secondRecorder.speak()
    second.tapMic()
    #expect(await until { second.pendingDelivery != nil })

    second.hostLeaving()
    #expect(second.isSettled)
    gate.finish()
    #expect(await until { Set(rig.queuedTexts) == ["First part.", "Second part."] })

    _ = await rig.resumeAndFinish(saying: "Third part.")
    #expect(rig.field.before == "Hello First part. Second part. Third part.")
    #expect(rig.queuedTexts == ["First part. Second part. Third part."])
  }

  @Test("a middle part that finishes after the wait timeout is reported missing and saved on its own")
  func middlePartFinishesLast() async {
    let rig = Rig(waitTimeout: .milliseconds(50))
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
}
