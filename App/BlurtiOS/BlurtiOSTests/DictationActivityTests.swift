#if DEBUG
  import BlurtEngine
  import Testing

  @testable import BlurtiOS

  @Suite("Performance diagnostic labels")
  @MainActor
  struct DictationActivityTests {
    @Test("active work takes precedence over an open listening window")
    func active() {
      #expect(DictationActivity(.connecting, listening: true) == .connecting)
      #expect(DictationActivity(.recording, listening: true) == .recording)
      #expect(DictationActivity(.transcribing, listening: true) == .transcribing)
      #expect(DictationActivity(.injecting) == .inserting)
    }

    @Test("no text or error detail can become a diagnostic label")
    func terminal() {
      let phases: [PipelinePhase] = [
        .idle, .pasted, .handedBack("private words"), .cancelled, .noTarget, .failed(.apiKeyMissing),
      ]
      for phase in phases {
        #expect(DictationActivity(phase).rawValue == "idle")
        #expect(DictationActivity(phase, listening: true).rawValue == "listening")
      }
    }
  }
#endif
