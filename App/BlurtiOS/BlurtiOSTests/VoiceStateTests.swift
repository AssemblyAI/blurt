import Testing

@testable import BlurtiOSCore

@Suite("Keyboard mic")
struct VoiceStateTests {
  @Test("The idle mic is actionable only when setup is complete")
  func ready() {
    let ready = VoiceState(phase: .idle, isReady: true)
    #expect(!ready.isWorking && !ready.dimmed)
    #expect(ready.accessibilityLabel == "Start dictation")
    #expect(ready.activity == nil)
    #expect(VoiceState(phase: .idle, isReady: false).dimmed)
  }

  @Test("Only the recording phase offers Finish")
  func recording() {
    let recording = VoiceState(phase: .recording, isReady: true)
    #expect(recording.isWorking && !recording.dimmed)
    #expect(recording.activity == "Listening…")
    #expect(recording.accessibilityLabel == "Finish dictation")
    for phase in [VoiceState.Phase.connecting, .processing] {
      let busy = VoiceState(phase: phase, isReady: true)
      #expect(busy.isWorking && busy.dimmed)
      #expect(busy.activity == (phase == .connecting ? "Starting…" : "Transcribing…"))
    }
  }
}
