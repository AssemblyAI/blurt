import BlurtEngine
import Foundation
import Testing
import UIKit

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

  @Test("leaving after finishing saves the words to the Library and inserts nothing")
  func leftWhileProcessing() async {
    let rig = Rig()
    rig.model.tapMic()
    rig.recorder.speak()
    rig.model.tapMic()
    rig.model.disappeared()
    #expect(rig.model.isSettled)
    rig.model.appeared()
    #expect(rig.model.voiceState.isReady)
    #expect(await until { rig.inbox.saved != nil })
    #expect(rig.inbox.saved?.entry.text == "there.")
    #expect(rig.inbox.saved?.duration == 0.5)
    #expect(rig.field.before == "Hello")
    #expect(rig.model.statusLine == "Dictation saved to Library")
    #expect(rig.recorder.stops == 1)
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
}
