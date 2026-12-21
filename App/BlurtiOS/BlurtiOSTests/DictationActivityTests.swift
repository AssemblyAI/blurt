#if DEBUG
  import BlurtEngine
  import Testing

  @testable import BlurtiOS

  @Suite("Performance diagnostic labels")
  @MainActor
  struct DictationActivityTests {
    @Test("active work uses a fixed diagnostic label")
    func active() {
      #expect(DictationActivity(.connecting) == .connecting)
      #expect(DictationActivity(.recording) == .recording)
      #expect(DictationActivity(.transcribing) == .transcribing)
      #expect(DictationActivity(.injecting) == .inserting)
    }

    @Test("no text or error detail can become a diagnostic label")
    func terminal() {
      let phases: [PipelinePhase] = [
        .idle, .pasted, .handedBack("private words"), .cancelled, .noTarget, .failed(.apiKeyMissing),
      ]
      for phase in phases {
        #expect(DictationActivity(phase).rawValue == "idle")
      }
    }
  }
#endif
