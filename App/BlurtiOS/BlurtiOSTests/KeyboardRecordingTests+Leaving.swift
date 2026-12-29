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

  @Test("leaving with exactly the minimum speech saves it")
  func hostLeavingAtMinSpeechSaves() async {
    let rig = Rig()
    rig.model.tapMic()
    rig.recorder.receive?(Data(repeating: 1, count: RecordingLimits.minPCMBytes), 0.3)
    rig.model.hostLeaving()
    #expect(rig.model.isSettled)
    #expect(await until { rig.inbox.saved != nil })
    #expect(rig.inbox.saved?.entry.text == "there.")
    #expect(rig.recorder.stops == 1)
  }

  @Test("an interruption at exactly the minimum speech transcribes it")
  func interruptedAtMinSpeech() async {
    let rig = Rig()
    rig.model.tapMic()
    rig.recorder.receive?(Data(repeating: 1, count: RecordingLimits.minPCMBytes), 0.5)
    rig.recorder.failure?()
    #expect(rig.model.voiceState.phase == .processing)
    #expect(await until { rig.model.isSettled })
    #expect(rig.field.before == "Hello there.")
  }

  @Test("leaving a voice note mid-recording stops the microphone and discards the take")
  func leftNoteWhileRecording() {
    let rig = Rig()
    rig.field.textContentType = .blurtVoiceNote
    rig.model.tapMic()
    rig.recorder.speak()
    rig.model.hostLeaving()
    #expect(rig.model.isSettled)
    #expect(rig.recorder.stops == 1)
    #expect(rig.inbox.saved == nil)
  }

  @Test("words that reach neither the field nor the Library are never reported as saved")
  func unsavedWithoutField() async {
    let left = Rig()
    left.model.saveKeyboardResult = nil
    left.model.tapMic()
    left.recorder.speak()
    left.model.tapMic()
    left.model.disappeared()
    left.model.appeared()
    #expect(await until { left.model.statusLine != nil })
    #expect(left.model.statusLine == "Dictation not saved. Try again.")

    let switched = Rig()
    switched.model.saveKeyboardResult = nil
    switched.model.tapMic()
    switched.recorder.speak()
    switched.model.tapMic()
    switched.field.documentIdentifier = UUID()
    #expect(await until { switched.model.isSettled })
    #expect(switched.field.before == "Hello")
    #expect(switched.model.statusLine == "Text field changed. Try again.")
  }
}
