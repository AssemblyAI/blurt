import Foundation
import Testing

@testable import BlurtiOSCore

@Suite("Home status")
struct HomeStatusTests {
  private static let launch = UUID()

  private func record(_ window: ListeningState.Window, idle: ListeningState.Idle = .held, until: Date? = Date())
    -> ListeningState
  {
    ListeningState(launchID: Self.launch, sequence: 1, window: window, idle: idle, micLive: true, windowUntil: until)
  }

  private func status(
    _ state: ListeningState?,
    minutes: Int = 15,
    error: String? = nil,
    denied: Bool = false,
    key: Bool = true,
    mic: Bool = true,
    keyboard: KeyboardSetup = .ready
  ) -> HomeStatus {
    HomeStatus(
      state: state,
      windowMinutes: minutes,
      error: error,
      micDenied: denied,
      hasKey: key,
      micGranted: mic,
      keyboard: keyboard
    )
  }

  @Test("the session is on while the record says a window exists — opening, open or paused — and off otherwise")
  func session() {
    #expect(status(record(.open)).label == "Dictation Session" && status(record(.open)).isOn)
    #expect(status(record(.opening)).isOn)
    #expect(status(record(.interrupted)).isOn)
    #expect(status(record(.closed)).label == "Dictation Session" && !status(record(.closed)).isOn)
    #expect(!status(record(.closing)).isOn)
    #expect(!status(nil).isOn)
  }

  @Test("the line says what to do, how long an idle session lasts, and what the mic does between dictations")
  func message() {
    #expect(status(nil).message.hasPrefix("Tap the green mic"))
    #expect(status(record(.closed)).message.hasPrefix("Tap the green mic"))
    #expect(status(record(.opening)).message == "Starting the session…")
    #expect(status(record(.interrupted)).message.hasPrefix("Microphone paused"))
    for minutes in [1, 15, 60] {
      #expect(status(record(.open), minutes: minutes).message.contains(KeepOpen.duration(minutes: minutes)))
    }
    #expect(status(record(.open, until: nil), minutes: 0).message.contains("until you turn off Dictation Session."))
    let manual = status(record(.open, idle: .pip, until: nil), minutes: 0)
    #expect(manual.message.contains("only while you dictate"))
    #expect(!manual.message.contains("inactivity"))
    #expect(status(record(.open)).message.contains("The microphone stays on"))
    #expect(status(record(.open, idle: .pip)).message.hasSuffix("The microphone is active only while you dictate."))
    #expect(status(record(.open), denied: true).message.hasPrefix("Blurt needs microphone access"))
  }

  @Test("a failed dictation's sentence is the card's error, held for the dwell DESIGN.md names")
  func error() {
    #expect(status(record(.open), error: "No network.").error == "No network.")
    #expect(status(record(.open)).error == nil)
    #expect(HomeStatus.errorDwell == 3)
  }

  @Test("keyboard setup follows both switches before first use and after revocation")
  func keyboardRegistration() {
    #expect(KeyboardSetup(enabled: false, fullAccess: false) == .missing)
    let removed = KeyboardSetup(enabled: false, fullAccess: true)
    #expect(removed == .missing)
    #expect(!status(nil, keyboard: removed).isSetUp)
    #expect(KeyboardSetup(enabled: true, fullAccess: false) == .needsFullAccess)
    #expect(KeyboardSetup(enabled: true, fullAccess: true) == .ready)
  }

  @Test("setup adds Blurt before asking for Full Access and home shows the next step")
  func keyboardInstructions() throws {
    let steps = KeyboardSetup.missing.instructions
    #expect(steps.count == 2)
    let add = try #require(steps.first)
    #expect(add.contains("General › Keyboard › Keyboards"))
    #expect(add.contains("Add New Keyboard and choose Blurt"))
    #expect(!add.contains("Full Access"))
    #expect(status(nil, keyboard: .missing).message == add)
    let allow = try #require(steps.last)
    #expect(allow.contains("Apps › Blurt › Keyboards"))
    #expect(allow.contains("Allow Full Access"))
    #expect(KeyboardSetup.needsFullAccess.instructions == [allow])
    #expect(status(nil, keyboard: .needsFullAccess).message == allow)
    #expect(KeyboardSetup.ready.instructions.isEmpty)
  }

  @Test("setup needs the key, the microphone and the keyboard")
  func setup() {
    #expect(status(record(.open)).isSetUp)
    #expect(!status(record(.open), key: false).isSetUp)
    #expect(!status(record(.open), mic: false).isSetUp)
    #expect(!status(record(.open), keyboard: .missing).isSetUp)
    let pending = status(record(.open), keyboard: .needsFullAccess)
    #expect(!pending.isSetUp && pending.message.hasPrefix("Finish setting up"))
    #expect(pending.message.contains("microphone stays on"))
    #expect(status(nil, key: false).message.contains("AssemblyAI"))
    #expect(status(nil, mic: false).message == "Allow microphone access to dictate.")
  }
}
