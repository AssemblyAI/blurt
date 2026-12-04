@preconcurrency @unsafe import AVFoundation
import Foundation
import Synchronization

// The steady-state half of the recorder's honesty: once `MicCapture` has
// installed a capture, notice it ending on its own (issue #551) rather than
// recording silence behind a `● REC` pill. Split from
// `CaptureSessionRecorder.swift` for the lint file-length budget.
extension CaptureSessionRecorder {
  /// The live parts of one armed watch, held in `state` so the observers, the
  /// stop and `deinit` all reach it under the one lock. The report-once latch,
  /// the stall tick and its timer are the device-free `Watchdog`'s.
  struct InterruptionWatch {
    var observers: [any NSObjectProtocol]
    let watchdog: CaptureInterruption.Watchdog

    func disarm() {
      watchdog.cancel()
      for observer in observers {
        NotificationCenter.default.removeObserver(observer)
      }
    }
  }

  /// Starts reporting, through `handler`, the first sign that this running
  /// capture ended without a stop: the device disconnecting, the session's
  /// runtime error, or frames ceasing for `CaptureInterruption.stallTimeout`.
  /// Called once, by `MicCapture.start()` in the turn it installs the recorder;
  /// `stopAndReadByteCount` disarms it before stopping, so a stop is never
  /// reported as one.
  ///
  /// `schedule` is the watchdog's timer and clock — the delivery queue's by
  /// default; the live suite passes its own to see the ticks stop.
  ///
  /// The handler runs on whichever thread raised the signal and must only hand
  /// off; it is never called under the lock.
  func watchForInterruption(
    schedule: CaptureInterruption.Schedule? = nil,
    _ handler: @escaping @Sendable (CaptureInterruption.Reason) -> Void
  ) {
    let watchdog = CaptureInterruption.Watchdog(
      schedule: schedule ?? .live(on: delegateQueue),
      frames: { [weak self] in self?.deliveredFrames ?? 0 },
      handler: handler
    )
    // The observers are built inside the lock, not handed into it: their tokens
    // aren't `Sendable`, and Swift 6's region checking refuses to move a value
    // from the caller's region into the lock's `inout sending` state. Nothing
    // here can re-enter the lock on this thread — a notification raised
    // meanwhile waits for it on its own.
    state.withLock { guarded in
      let center = NotificationCenter.default
      let runtimeError = AVCaptureSession.runtimeErrorNotification
      let disconnected = AVCaptureDevice.wasDisconnectedNotification
      var observers = [
        center.addObserver(forName: runtimeError, object: session, queue: nil) { [weak self] notification in
          let code = (notification.userInfo?[AVCaptureSessionErrorKey] as? NSError)?.code
          self?.reportInterruption(.sessionError(code: code))
        }
      ]
      if let device {
        observers.append(
          center.addObserver(forName: disconnected, object: device, queue: nil) { [weak self] _ in
            self?.reportInterruption(.deviceDisconnected)
          }
        )
      }
      guarded.watch = InterruptionWatch(observers: observers, watchdog: watchdog)
    }
  }

  /// Ends the watch — the stop path's first step, and `deinit`'s.
  func disarmInterruptionWatch() {
    state.withLock { guarded in
      guarded.watch?.disarm()
      guarded.watch = nil
    }
  }

  private func reportInterruption(_ reason: CaptureInterruption.Reason) {
    let watchdog = state.withLock { $0.watch?.watchdog }
    watchdog?.report(reason)
  }
}
