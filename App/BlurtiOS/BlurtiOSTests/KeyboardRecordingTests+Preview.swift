import BlurtEngine
import Foundation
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
}
