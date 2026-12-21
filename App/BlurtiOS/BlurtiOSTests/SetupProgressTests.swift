import Testing

@testable import BlurtiOSCore

@Suite("First-run setup")
struct SetupProgressTests {
  @Test("setup adds Blurt before asking for Full Access")
  func keyboardInstructions() throws {
    let removed = KeyboardSetup(enabled: false, fullAccess: true)
    #expect(removed == .missing)
    #expect(KeyboardSetup(enabled: true, fullAccess: false) == .needsFullAccess)
    #expect(KeyboardSetup(enabled: true, fullAccess: true) == .ready)

    let steps = removed.instructions
    #expect(steps.count == 2)
    let add = try #require(steps.first)
    #expect(add.contains("General › Keyboard › Keyboards"))
    #expect(add.contains("Add New Keyboard and choose Blurt"))
    #expect(!add.contains("Full Access"))
    let allow = try #require(steps.last)
    #expect(allow.contains("Apps › Blurt › Keyboards"))
    #expect(allow.contains("Allow Full Access"))
    #expect(KeyboardSetup.needsFullAccess.instructions == [allow])
    #expect(KeyboardSetup.ready.instructions.isEmpty)
  }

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
