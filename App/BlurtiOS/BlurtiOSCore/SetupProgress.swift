/// Whether the app opens on its first-run setup screen or on its tabs: setup
/// first, then the app, with the steps moving
/// into Settings once they are done.
package nonisolated enum SetupProgress {
  /// Microphone permission as setup cares about it, without importing AVFoundation into core.
  package enum MicrophoneAccess: Equatable, Sendable {
    case undetermined, denied, granted

    package var isGranted: Bool { self == .granted }
  }

  /// Which single step setup highlights next once connected to AssemblyAI.
  package enum NextAction: Equatable, Sendable {
    case reviewPrivacy, requestMicrophone, openMicrophoneSettings, openKeyboardSettings, complete
  }

  /// Set when the user leaves the setup screen with a key in place, so the
  /// steps they skipped (the microphone, the keyboard) don't hold the app back.
  package static let finishedKey = "SetupFinished"

  package static let totalSteps = 5

  /// The steps after connecting to AssemblyAI, on first run and in Settings.
  package static func complete(consented: Bool, microphone: MicrophoneAccess, keyboard: KeyboardSetup) -> Bool {
    consented && microphone.isGranted && keyboard == .ready
  }

  /// How many of the five setup checklist rows are complete once connected.
  package static func completedSteps(consented: Bool, microphone: MicrophoneAccess, keyboard: KeyboardSetup) -> Int {
    1
      + (consented ? 1 : 0)
      + (microphone.isGranted ? 1 : 0)
      + (keyboard != .missing ? 1 : 0)
      + (keyboard == .ready ? 1 : 0)
  }

  /// Guides setup one action at a time: privacy first, then the in-app
  /// microphone alert before sending the user out to iOS Settings. When
  /// microphone access was already denied, one trip to Settings covers both.
  package static func nextAction(
    consented: Bool, microphone: MicrophoneAccess, keyboard: KeyboardSetup
  ) -> NextAction {
    guard consented else {
      return .reviewPrivacy
    }
    switch microphone {
    case .undetermined:
      return .requestMicrophone

    case .denied:
      return keyboard == .ready ? .openMicrophoneSettings : .openKeyboardSettings

    case .granted:
      return keyboard == .ready ? .complete : .openKeyboardSettings
    }
  }

  /// One-line hint under Finish Setup on the Dictation tab.
  package static func nextStepSummary(
    consented: Bool, microphone: MicrophoneAccess, keyboard: KeyboardSetup
  ) -> String? {
    switch nextAction(consented: consented, microphone: microphone, keyboard: keyboard) {
    case .reviewPrivacy:
      "Review dictation privacy before enabling keyboard dictation."

    case .requestMicrophone:
      "Allow microphone access so the keyboard can hear you dictate."

    case .openMicrophoneSettings:
      "In Settings, go to Apps › Blurt and turn on Microphone."

    case .openKeyboardSettings:
      keyboard.instructions.first

    case .complete:
      nil
    }
  }

  /// The setup screen shows without a key, which nothing works without, and
  /// until the user has either finished every step or chosen to start anyway.
  package static func needsSetup(hasKey: Bool, isSetUp: Bool, finished: Bool) -> Bool {
    !hasKey || (!finished && !isSetUp)
  }
}
