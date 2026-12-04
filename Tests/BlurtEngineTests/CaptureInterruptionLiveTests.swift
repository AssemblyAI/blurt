#if os(macOS)
  import Foundation
  import Synchronization
  import Testing

  @testable import BlurtEngine

  /// The recorder's interruption watch on a real device (issue #573): the half
  /// `CaptureWatchdogTests` can't reach — that `stopAndReadByteCount` and
  /// `deinit` really do disarm a recorder's watch, and that an ordinary capture
  /// and stop is never reported as an interruption.
  ///
  /// Gated on BLURT_LIVE_AUDIO_TESTS=1 like the other capture suites, and run in
  /// check.yml's `live-tests` job with the noise playing: the full capture
  /// needs a signal to pass the liveness gate.
  @Suite(
    "Capture interruption watch (live)",
    ConditionTrait.requiresLiveAudio,
    .tags(.liveAudio),
    .serialized,
    .timeLimit(.minutes(1)))
  struct CaptureInterruptionLiveTests {
    /// A ticker that never ticks and records being stopped — the watch's timer,
    /// as far as these tests need one.
    final class StopWitness: CaptureInterruption.Ticker {
      private let stopped = Mutex(false)

      var wasStopped: Bool { stopped.withLock { $0 } }

      var schedule: CaptureInterruption.Schedule {
        CaptureInterruption.Schedule(interval: .seconds(3_600), now: { .now }, start: { _, _ in self })
      }

      func cancel() {
        stopped.withLock { $0 = true }
      }
    }

    @Test("a stop disarms the recorder's watch")
    func stopDisarmsTheWatch() async throws {
      await LiveAudioDevice.acquire()
      defer { LiveAudioDevice.release() }

      let witness = StopWitness()
      let recorder = try await CaptureSessionRecorder.make(pinnedUID: nil)
      recorder.watchForInterruption(schedule: witness.schedule) { _ in
        Issue.record("a recorder that never ran reported an interruption")
      }
      #expect(!witness.wasStopped)

      _ = recorder.stopAndReadByteCount()

      #expect(witness.wasStopped)
    }

    @Test("a recorder dropped while armed stops its watchdog")
    func droppedRecorderStopsItsWatchdog() async throws {
      await LiveAudioDevice.acquire()
      defer { LiveAudioDevice.release() }

      let witness = StopWitness()
      weak var dropped: CaptureSessionRecorder?
      do {
        let recorder = try await CaptureSessionRecorder.make(pinnedUID: nil)
        recorder.watchForInterruption(schedule: witness.schedule) { _ in
          // Dropped before it could run: only the ticker's stop is under test.
        }
        dropped = recorder
      }

      // AVFoundation may let go of the recorder a beat after the scope ends (the
      // `make` hop's temporaries, the data output's delegate), so wait for the
      // release itself; the bound only catches a real leak.
      // wall-clock-ok: drives real hardware or a real app, which run on real time
      let deadline = ContinuousClock().now.advanced(by: .seconds(2))
      // wall-clock-ok: drives real hardware or a real app, which run on real time
      while dropped != nil, ContinuousClock().now < deadline {
        // wall-clock-ok: the poll inside a bounded wait for the event
        try await Task.sleep(for: .milliseconds(20))
      }

      #expect(dropped == nil, "the watch must not keep its recorder alive")
      #expect(witness.wasStopped)
    }

    @Test("an ordinary capture and stop is never reported as an interruption")
    func ordinaryStopIsNotAnInterruption() async throws {
      await LiveAudioDevice.acquire()
      defer { LiveAudioDevice.release() }

      let reports = Mutex<[CaptureInterruption]>([])
      let mic = MicCapture { .systemDefault }
      await mic.onInterruption { interruption in
        reports.withLock { $0.append(interruption) }
      }

      _ = try await mic.start()
      // Two seconds is eight watchdog ticks on a live capture.
      // wall-clock-ok: drives real hardware or a real app, which run on real time
      try await Task.sleep(for: .seconds(2))
      let bytes = await mic.stop()
      // A stall timeout and more after the stop, for a report the disarm rules out.
      // wall-clock-ok: a check that something did NOT happen
      try await Task.sleep(for: CaptureInterruption.stallTimeout + .milliseconds(500))

      #expect(bytes > 0, "the capture recorded nothing — is the noise playing?")
      #expect(reports.withLock { $0 }.isEmpty)
    }
  }
#endif
