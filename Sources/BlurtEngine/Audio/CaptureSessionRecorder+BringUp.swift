import AVFoundation
import Dispatch

// The bring-up's edges, split from CaptureSessionRecorder.swift for the
// file-length budget: how long `make` and `record()` may take, how an open
// ended, and what a refused input build is reported as.

extension CaptureSessionRecorder {
  /// How `record()` ended.
  enum Opening: Sendable {
    /// The session is running.
    case running
    /// There is no input to open, or the session would not start.
    case noDevice
    /// The open outlasted `bringUpDeadline`, or the caller was cancelled
    /// during it; it is still in flight on `controlQueue`.
    case stalled
  }

  /// How long `make` and `record()` wait on `controlQueue` before giving the
  /// press up: past any real route change (the slowest measured open is ~600 ms,
  /// on a USB interface), and the same five seconds the iPhone's
  /// `ListeningWindow.openTimeout` allows.
  static let bringUpDeadline: Duration = .seconds(5)

  /// A late open belongs to the control queue until it returns. Only then
  /// can the recorder stop safely. An on-time result belongs to MicCapture.
  static func open(
    on queue: DispatchQueue,
    until expiry: @escaping @Sendable () async -> Void,
    start: @escaping @Sendable () -> Bool,
    discard: @escaping @Sendable () -> Void
  ) async -> Opening {
    let opened = await BoundedHop.run(on: queue, until: expiry) { _ in
      discard()
    } _: {
      start() ? Opening.running : .noDevice
    }
    return opened ?? .stalled
  }

  /// The error a refused `AVCaptureDeviceInput` build is reported as. A missing
  /// microphone grant becomes `.microphonePermissionMissing` — a setup blocker
  /// the host routes to its permission step — rather than a generic "Audio
  /// capture failed: The operation couldn't be completed…" flash. Anything else
  /// passes through, for `DictationSession` to wrap as `.audioCaptureFailed`.
  ///
  /// This covers hosts that don't check the grant at press: the Mac app's
  /// readiness check refuses the press before the build is ever reached.
  static func inputFailure(_ error: any Error) -> any Error {
    guard (error as? AVError)?.code == .applicationIsNotAuthorizedToUseDevice else {
      return error
    }
    return BlurtError.microphonePermissionMissing
  }

  /// `bringUpDeadline` as `BoundedHop`'s expiry.
  @Sendable
  static func bringUpExpiry() async {
    try? await Task.sleep(for: bringUpDeadline)  // wall-clock-ok: the production deadline itself
  }
}
