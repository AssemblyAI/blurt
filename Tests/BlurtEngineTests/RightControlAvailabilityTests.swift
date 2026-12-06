import Testing

@testable import BlurtEngine

@Suite("RightControlAvailability")
struct RightControlAvailabilityTests {
  @Test("unseen until a press is recorded, then remembered")
  func marksSeen() {
    let defaults = freshDefaults()
    #expect(!RightControlAvailability(defaults: defaults).isSeen)
    RightControlAvailability(defaults: defaults).markSeen()
    #expect(RightControlAvailability(defaults: defaults).isSeen)
  }

  @Test("right ⌃ is listed disabled, saying how to enable it, until a press is seen")
  func rightControlEntry() {
    #expect(
      RightControlAvailability.menuEntry(for: .rightControl, rightControlSeen: false)
        == .init(title: "Right Control (press once to enable)", isEnabled: false)
    )
    #expect(
      RightControlAvailability.menuEntry(for: .rightControl, rightControlSeen: true)
        == .init(title: "Right Control", isEnabled: true)
    )
  }

  @Test("every other key is listed by name and enabled either way", arguments: [false, true])
  func otherKeys(seen: Bool) {
    for key in TriggerKey.allCases where key != .rightControl {
      #expect(
        RightControlAvailability.menuEntry(for: key, rightControlSeen: seen)
          == .init(title: key.spokenName, isEnabled: true)
      )
    }
  }
}
