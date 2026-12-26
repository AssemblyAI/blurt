import Testing
import UIKit

@testable import BlurtiOSCore

extension KeyboardRecordingTests {
  @MainActor
  private final class Shown {
    var count = 0
  }

  @Test("Preview survives a check of the same field and stays hidden once the field takes a password")
  func previewFollowsField() async {
    let (drafts, script) = AsyncStream.makeStream(of: String.self)
    let shown = Shown()
    let rig = Rig()
    rig.model.makeTranscriber = {
      StubTranscriber(text: "there.", script: drafts) { await MainActor.run { shown.count += 1 } }
    }
    rig.model.tapMic()
    rig.recorder.speak()
    script.yield("their")
    #expect(await until { shown.count == 1 })
    rig.model.updatePreviewField(rig.field.documentIdentifier)
    #expect(rig.model.recordingPreview == "their")

    rig.field.textContentType = .password
    rig.model.updatePreviewField(rig.field.documentIdentifier)
    #expect(rig.model.recordingPreview.isEmpty)
    script.yield("there")
    #expect(await until { shown.count == 2 })
    #expect(rig.model.recordingPreview.isEmpty)

    script.finish()
    rig.model.cancel()
  }

  @Test("rapid back-to-back dictation presses and cancel-restarts stay responsive without dropping words")
  func rapidBackToBackPresses() async {
    let rig = Rig()
    rig.field.before = ""
    var utterance = 0
    rig.model.makeTranscriber = {
      utterance += 1
      return StubTranscriber(text: "word\(utterance)")
    }

    // Rapid cancel during connecting followed immediately by a fresh start.
    for _ in 1...3 {
      rig.model.tapMic()
      #expect(rig.model.voiceState.phase == .connecting)
      rig.model.cancel()
      #expect(rig.model.isSettled)
    }

    // Rapid back-to-back start -> speak -> finish -> settle -> immediate next start.
    for index in 1...6 {
      rig.model.tapMic()
      #expect(rig.model.voiceState.phase == .connecting)
      // Extra taps during connecting must not stop or double-start capture.
      rig.model.tapMic()
      #expect(rig.model.voiceState.phase == .connecting)
      rig.recorder.speak()
      #expect(rig.model.voiceState.isRecording)
      rig.model.tapMic()
      #expect(rig.model.voiceState.phase == .processing)
      // Extra taps during processing are ignored.
      rig.model.tapMic()
      #expect(await until { rig.model.isSettled })
      #expect(rig.model.statusLine == nil)
      #expect(rig.field.before.hasSuffix("word\(index + 3)"))
    }

    #expect(rig.field.before == "word4 word5 word6 word7 word8 word9")
    #expect(rig.model.voiceState.phase == .idle)
    #expect(rig.model.voiceState.isReady)
  }
}
