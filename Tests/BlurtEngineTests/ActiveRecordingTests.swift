#if os(macOS)
  import Foundation
  import Testing

  @testable import BlurtEngine

  @Suite("Active recording")
  @MainActor
  struct ActiveRecordingTests {
    /// Whether the display is being kept awake, as the system would see it.
    @MainActor
    private final class DisplaySleep {
      private(set) var isBlocked = false

      func hold() -> ScreenSleepHold {
        ScreenSleepHold(
          reason: "Test recording",
          beginActivity: { _ in
            self.isBlocked = true
            return NSObject()
          },
          endActivity: { _ in self.isBlocked = false }
        )
      }
    }

    private let recorder = StubRecordingCapture()
    private let session = StubLiveSession()
    private let display = DisplaySleep()
    private let folder = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)

    private func start() throws -> ActiveRecording {
      try ActiveRecording.start(
        at: folder.appending(path: "Recording.m4a"),
        recorder: recorder,
        realtime: session,
        sleepHold: display.hold()
      ) {
        Task {
          // No turns to apply.
        }
      }
    }

    @Test("the display stays awake while capturing, and may sleep while paused and after Stop")
    func displaySleep() throws {
      defer { try? FileManager.default.removeItem(at: folder) }
      let recording = try start()
      #expect(display.isBlocked)
      recording.pause(on: recorder)
      #expect(!display.isBlocked)
      try recording.resume(on: recorder)
      #expect(display.isBlocked)
      recording.endCapture(on: recorder)
      #expect(!display.isBlocked)
    }

    @Test("throwing a recording away lets the display sleep")
    func abortReleasesDisplay() throws {
      defer { try? FileManager.default.removeItem(at: folder) }
      let recording = try start()
      recording.abort(on: recorder)
      #expect(!display.isBlocked)
    }

    @Test("a session that drains in time finishes, and isn't cancelled")
    func finishes() async throws {
      defer { try? FileManager.default.removeItem(at: folder) }
      let recording = try start()
      recording.endCapture(on: recorder)
      let finished = await recording.awaitFinish(on: TestClock(), timeout: ActiveRecording.finishingTimeout)
      #expect(finished)
      #expect(session.events == ["start", "finish"])
    }

    @Test("a wait that is itself cancelled hasn't finished, and closes the session")
    func cancelledWait() async throws {
      defer { try? FileManager.default.removeItem(at: folder) }
      let clock = TestClock()
      let hungFinish = AsyncGate()
      defer { hungFinish.open() }
      session.holdFinish(on: hungFinish)
      let recording = try start()
      recording.endCapture(on: recorder)
      let wait = Task { await recording.awaitFinish(on: clock, timeout: ActiveRecording.finishingTimeout) }
      await clock.waitUntilSleeping(for: ActiveRecording.finishingTimeout)
      wait.cancel()
      let finished = await wait.value
      try #require(!finished)
      try await waitUntil { session.cancelled }
    }
  }
#endif
