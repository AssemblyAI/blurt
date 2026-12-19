import Foundation
import Testing

@testable import BlurtiOSCore

/// Automatic sessions and the user's explicit opt-out.
@Suite("Session auto-start")
struct SessionAutoStartTests {
  private func freshDefaults() throws -> UserDefaults {
    let name = "SessionAutoStartTests.\(UUID().uuidString)"
    let defaults = try #require(UserDefaults(suiteName: name))
    defaults.removePersistentDomain(forName: name)
    return defaults
  }

  private func starts(
    open: Bool = false, setupComplete: Bool = true, handsFree: Bool = true, off: Bool = false
  ) -> Bool {
    SessionAutoStart.shouldStart(windowOpen: open, setupComplete: setupComplete, handsFree: handsFree, turnedOff: off)
  }

  @Test("only hands-free dictation with a fully configured keyboard starts a new session")
  func shouldStart() {
    #expect(starts())
    #expect(!starts(handsFree: false))
    #expect(!starts(setupComplete: false))
    #expect(!starts(open: true))
    #expect(!starts(off: true))
  }

  @Test("off by the switch sticks until the user asks for a session again")
  func turnedOff() throws {
    let defaults = try freshDefaults()
    #expect(!SessionAutoStart.isTurnedOff(in: defaults))
    SessionAutoStart.setTurnedOff(true, in: defaults)
    #expect(SessionAutoStart.isTurnedOff(in: defaults))
    SessionAutoStart.setTurnedOff(false, in: defaults)
    #expect(!SessionAutoStart.isTurnedOff(in: defaults))
  }
}
