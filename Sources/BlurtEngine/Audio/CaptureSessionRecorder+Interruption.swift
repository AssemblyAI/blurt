@preconcurrency @unsafe import AVFoundation
import Dispatch
import Foundation
import Synchronization

// The steady-state half of the recorder's honesty: once `MicCapture` has
// installed a capture, notice it ending on its own (issue #551) rather than
// recording silence behind a `● REC` pill. Split from
// `CaptureSessionRecorder.swift` for the lint file-length budget.
extension CaptureSessionRecorder {
  /// The live parts of one armed watch, held in `state` so the three signals,
  /// the stop and `deinit` all reach it under the one lock.
  struct InterruptionWatch {
    /// Called once, with the first signal; nil once it has been.
    var handler: (@Sendable (CaptureInterruption.Reason) -> Void)?
    var observers: [any NSObjectProtocol]
    var timer: any DispatchSourceTimer
    var stall: CaptureInterruption.StallWatch

    /// Takes the handler for the one report there will be, and stops the
    /// watchdog — a second signal (a disconnect usually raises a runtime error
    /// too) finds nothing to call.
    mutating func fire() -> (@Sendable (CaptureInterruption.Reason) -> Void)? {
      timer.cancel()
      defer { handler = nil }
      return handler
    }

    func disarm() {
      timer.cancel()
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
  /// The handler runs on whichever thread raised the signal and must only hand
  /// off; it is never called under the lock.
  func watchForInterruption(_ handler: @escaping @Sendable (CaptureInterruption.Reason) -> Void) {
    let interval = DispatchTimeInterval.milliseconds(Int(CaptureInterruption.watchdogInterval.milliseconds))
    // Built inside the lock, not handed into it: the observer tokens and the
    // timer aren't `Sendable`, and Swift 6's region checking refuses to move a
    // value from the caller's region into the lock's `inout sending` state.
    // Nothing here can re-enter the lock on this thread — a notification raised
    // meanwhile waits for it on its own, and the timer's queue waits too.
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
      // On the delivery queue, beside the delegate whose count it reads.
      // Activated before it is stored: libdispatch traps on releasing a source
      // that was never activated.
      let timer = DispatchSource.makeTimerSource(queue: delegateQueue)
      timer.schedule(deadline: .now() + interval, repeating: interval)
      timer.setEventHandler { [weak self] in
        self?.checkForStall()
      }
      timer.activate()
      guarded.watch = InterruptionWatch(
        handler: handler,
        observers: observers,
        timer: timer,
        stall: CaptureInterruption.StallWatch(frames: guarded.frameCount, at: .now)
      )
    }
  }

  /// Ends the watch — the stop path's first step, and `deinit`'s.
  func disarmInterruptionWatch() {
    state.withLock { guarded in
      guarded.watch?.disarm()
      guarded.watch = nil
    }
  }

  /// The watchdog's tick: has the frame count stood still for the stall
  /// timeout?
  private func checkForStall() {
    let stalled = state.withLock { guarded in
      guarded.watch?.stall.observe(frames: guarded.frameCount, at: .now) ?? false
    }
    if stalled {
      reportInterruption(.framesStalled)
    }
  }

  private func reportInterruption(_ reason: CaptureInterruption.Reason) {
    let handler = state.withLock { guarded in
      guarded.watch?.fire()
    }
    handler?(reason)
  }
}
