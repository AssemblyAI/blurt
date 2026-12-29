import BlurtEngine
import Foundation
import Testing

@testable import BlurtiOSCore

extension KeyboardRecordingTests {
  @Test("an interruption transcribes and inserts what was already said")
  func interrupted() async {
    let rig = Rig()
    rig.model.tapMic()
    rig.recorder.speak()
    rig.recorder.failure?()
    #expect(rig.model.voiceState.phase == .processing)
    #expect(await until { rig.model.isSettled })
    #expect(rig.field.before == "Hello there.")
    #expect(rig.inbox.saved?.entry.text == "there.")
    #expect(rig.recorder.stops == 1)
  }

  private func expectSavedAfterLeaving(_ rig: Rig) async {
    rig.model.appeared()
    #expect(rig.model.voiceState.isReady)
    #expect(await until { rig.inbox.saved != nil })
    #expect(rig.inbox.saved?.entry.text == "there.")
    #expect(rig.inbox.saved?.duration == 0.5)
    #expect(rig.field.before == "Hello")
    #expect(rig.model.statusLine == "Dictation saved to Library")
    #expect(rig.recorder.stops == 1)
  }

  @Test("leaving after finishing saves the words to the Library and inserts nothing")
  func leftWhileProcessing() async {
    let rig = Rig()
    rig.model.tapMic()
    rig.recorder.speak()
    rig.model.tapMic()
    rig.model.disappeared()
    #expect(rig.model.isSettled)
    await expectSavedAfterLeaving(rig)
  }

  @Test("leaving a voice note while it processes discards the take")
  func leftNoteDraft() async {
    let rig = Rig()
    rig.field.textContentType = .blurtVoiceNote
    rig.model.tapMic()
    rig.recorder.speak()
    rig.model.tapMic()
    rig.model.disappeared()
    await Task.yield()
    #expect(rig.model.isSettled)
    #expect(rig.inbox.saved == nil)
    #expect(rig.field.before == "Hello")
  }

  @Test("screen lock or host backgrounding mid-recording finishes and saves speech instead of aborting")
  func hostLeavingWhileRecordingPreservesSpeech() async {
    let rig = Rig()
    rig.model.tapMic()
    rig.recorder.speak()
    #expect(rig.model.voiceState.phase == .recording)
    rig.model.hostLeaving()
    #expect(!rig.model.isOnScreen)
    #expect(rig.model.isSettled)
    await expectSavedAfterLeaving(rig)
  }

  @Test("screen lock or host backgrounding before minimum speech cancels without saving")
  func hostLeavingBeforeMinSpeechCancels() async {
    let rig = Rig()
    rig.model.tapMic()
    rig.recorder.receive?(Data(repeating: 1, count: RecordingLimits.minPCMBytes / 2), 0.3)
    #expect(rig.model.voiceState.phase == .recording)
    rig.model.hostLeaving()
    await Task.yield()
    #expect(rig.model.isSettled)
    #expect(rig.inbox.saved == nil)
    #expect(rig.recorder.stops == 1)
  }
}
