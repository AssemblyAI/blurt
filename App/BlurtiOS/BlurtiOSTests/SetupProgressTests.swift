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
    #expect(!SetupProgress.complete(consented: false, microphone: .granted, keyboard: .ready))
    #expect(!SetupProgress.complete(consented: true, microphone: .undetermined, keyboard: .ready))
    #expect(!SetupProgress.complete(consented: true, microphone: .denied, keyboard: .ready))
    #expect(!SetupProgress.complete(consented: true, microphone: .granted, keyboard: .missing))
    #expect(!SetupProgress.complete(consented: true, microphone: .granted, keyboard: .needsFullAccess))
    #expect(SetupProgress.complete(consented: true, microphone: .granted, keyboard: .ready))
  }

  @Test("completedSteps counts connected plus every finished checklist row")
  func completedStepCounts() {
    #expect(SetupProgress.totalSteps == 5)
    #expect(SetupProgress.completedSteps(consented: false, microphone: .undetermined, keyboard: .missing) == 1)
    #expect(SetupProgress.completedSteps(consented: true, microphone: .denied, keyboard: .missing) == 2)
    #expect(SetupProgress.completedSteps(consented: true, microphone: .granted, keyboard: .missing) == 3)
    #expect(SetupProgress.completedSteps(consented: true, microphone: .granted, keyboard: .needsFullAccess) == 4)
    #expect(SetupProgress.completedSteps(consented: true, microphone: .granted, keyboard: .ready) == 5)
    #expect(SetupProgress.completedSteps(consented: false, microphone: .undetermined, keyboard: .ready) == 3)
  }

  @Test("setup reveals one action at a time and combines Settings trips when microphone was denied")
  func nextActionAndSummary() {
    #expect(
      SetupProgress.nextAction(consented: false, microphone: .granted, keyboard: .ready) == .reviewPrivacy
    )
    #expect(
      SetupProgress.nextStepSummary(consented: false, microphone: .granted, keyboard: .ready)?.contains("privacy")
        == true
    )

    for keyboard in [KeyboardSetup.missing, .needsFullAccess, .ready] {
      #expect(
        SetupProgress.nextAction(consented: true, microphone: .undetermined, keyboard: keyboard) == .requestMicrophone
      )
    }
    #expect(
      SetupProgress.nextStepSummary(consented: true, microphone: .undetermined, keyboard: .missing)?
        .contains("microphone") == true
    )

    #expect(
      SetupProgress.nextAction(consented: true, microphone: .denied, keyboard: .ready) == .openMicrophoneSettings
    )
    #expect(
      SetupProgress.nextStepSummary(consented: true, microphone: .denied, keyboard: .ready)?
        .contains("turn on Microphone") == true
    )

    #expect(
      SetupProgress.nextAction(consented: true, microphone: .denied, keyboard: .missing) == .openKeyboardSettings
    )
    #expect(
      SetupProgress.nextAction(consented: true, microphone: .denied, keyboard: .needsFullAccess)
        == .openKeyboardSettings
    )
    #expect(
      SetupProgress.nextAction(consented: true, microphone: .granted, keyboard: .missing) == .openKeyboardSettings
    )
    #expect(
      SetupProgress.nextStepSummary(consented: true, microphone: .granted, keyboard: .missing)
        == KeyboardSetup.missing.instructions.first
    )
    #expect(
      SetupProgress.nextAction(consented: true, microphone: .granted, keyboard: .needsFullAccess)
        == .openKeyboardSettings
    )
    #expect(
      SetupProgress.nextStepSummary(consented: true, microphone: .granted, keyboard: .needsFullAccess)
        == KeyboardSetup.needsFullAccess.instructions.first
    )

    #expect(SetupProgress.nextAction(consented: true, microphone: .granted, keyboard: .ready) == .complete)
    #expect(SetupProgress.nextStepSummary(consented: true, microphone: .granted, keyboard: .ready) == nil)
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
