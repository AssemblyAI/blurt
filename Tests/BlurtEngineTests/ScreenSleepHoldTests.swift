#if os(macOS)
  import Foundation
  import Testing

  @testable import BlurtEngine

  @MainActor
  @Suite("Screen sleep hold")
  struct ScreenSleepHoldTests {
    @Test("Holding and releasing display sleep is idempotent and releases on deinit")
    func holdLifecycle() {
      var begun: [String] = []
      var ended = 0

      do {
        let hold = ScreenSleepHold(
          reason: "Test recording",
          beginActivity: { reason in
            begun.append(reason)
            return NSObject()
          },
          endActivity: { _ in
            ended += 1
          }
        )

        #expect(!hold.isHeld)
        hold.setHeld(false)
        #expect(ended == 0)

        hold.setHeld(true)
        hold.setHeld(true)
        #expect(hold.isHeld)
        #expect(begun == ["Test recording"])

        hold.setHeld(false)
        hold.setHeld(false)
        #expect(!hold.isHeld)
        #expect(ended == 1)

        // Re-acquire and let deinit release the assertion.
        hold.setHeld(true)
        #expect(begun.count == 2)
      }

      #expect(ended == 2)
    }

    @Test("Default ProcessInfo activity can be acquired and released cleanly")
    func defaultProcessInfoActivity() {
      let hold = ScreenSleepHold(reason: "Unit test sleep hold")
      hold.setHeld(true)
      #expect(hold.isHeld)
      hold.setHeld(false)
      #expect(!hold.isHeld)
    }
  }
#endif
