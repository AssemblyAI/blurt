import Testing

@testable import BlurtiOSCore

@Suite("First-run setup")
struct SetupProgressTests {
  @Test("Done requires dictation consent, microphone access and both keyboard switches")
  func completion() {
    #expect(!SetupProgress.complete(consented: false, microphoneGranted: true, keyboard: .ready))
    #expect(!SetupProgress.complete(consented: true, microphoneGranted: false, keyboard: .ready))
    #expect(!SetupProgress.complete(consented: true, microphoneGranted: true, keyboard: .missing))
    #expect(!SetupProgress.complete(consented: true, microphoneGranted: true, keyboard: .needsFullAccess))
    #expect(SetupProgress.complete(consented: true, microphoneGranted: true, keyboard: .ready))
  }

  @Test("no key always means the setup screen; a key plus finishing or every step done means the tabs")
  func routing() {
    #expect(SetupProgress.needsSetup(hasKey: false, isSetUp: false, finished: true))
    #expect(SetupProgress.needsSetup(hasKey: false, isSetUp: true, finished: true))
    #expect(SetupProgress.needsSetup(hasKey: true, isSetUp: false, finished: false))
    #expect(!SetupProgress.needsSetup(hasKey: true, isSetUp: false, finished: true))
    #expect(!SetupProgress.needsSetup(hasKey: true, isSetUp: true, finished: false))
  }
}
