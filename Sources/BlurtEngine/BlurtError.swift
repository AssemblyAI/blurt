public import Foundation

public enum BlurtError: Error, Sendable {
  case accessibilityPermissionMissing
  /// Microphone access is denied or was revoked — turned off in System
  /// Settings, reset with `tccutil`, or invalidated by a signing-identity
  /// change. A setup step (`PipelinePhase.setupBlocker`), not a capture fault:
  /// the host sends the user to the permission step instead of flashing red.
  case microphonePermissionMissing
  case apiKeyMissing
  /// A key is saved, but the transcription service refused it
  /// (`TranscriberError.credentialRejected`): mistyped, rotated, revoked by a
  /// team admin, or deleted in the dashboard. A setup blocker like
  /// `.apiKeyMissing`, so the host takes the user to the key rather than
  /// flashing red on every press.
  case apiKeyRejected
  case sttFailed(underlying: any Error)
  /// The app captured as the paste target quit or refused activation, or the
  /// ⌘V couldn't be synthesized. When `KeyInjector.insert` throws this it has
  /// already left the transcript on the clipboard, so the pipeline degrades it
  /// to the quiet "copied" notice (`.noTarget`) — the red flash carrying this
  /// description only appears when the session relabels an untyped injection
  /// error, where nothing was copied.
  case targetAppLost
  case audioCaptureFailed(underlying: any Error)
  /// Nothing editable was focused at paste time, so the transcript was left on
  /// the clipboard instead of synthesizing a ⌘V that macOS would just reject with
  /// a beep. Not a fault — the pipeline maps it to a quiet "copied" notice, not
  /// the red error flash.
  case noEditableTarget
}

extension BlurtError {
  /// Stable, machine-greppable case label for the developer-mode error log
  /// (`DictationLog.appendError`). Distinct from `errorDescription`, which is
  /// human-facing copy that carries a localized underlying description — fine to
  /// read, useless to aggregate on, and free to be reworded. This is the field a
  /// `grep '"kind":"sttFailed"' errors.jsonl` counts.
  ///
  /// Exhaustive for the same reason as `isSetupBlocker`: a new case must not
  /// silently land in the log under a neighbour's name.
  var diagnosticName: String {
    switch self {
    case .accessibilityPermissionMissing:
      "accessibilityPermissionMissing"

    case .microphonePermissionMissing:
      "microphonePermissionMissing"

    case .apiKeyMissing:
      "apiKeyMissing"

    case .apiKeyRejected:
      "apiKeyRejected"

    case .sttFailed:
      "sttFailed"

    case .targetAppLost:
      "targetAppLost"

    case .audioCaptureFailed:
      "audioCaptureFailed"

    case .noEditableTarget:
      "noEditableTarget"
    }
  }

  /// Whether an error *thrown by the injector* means "transcription worked, the
  /// words just couldn't be pasted, and they're on the clipboard" — which the
  /// pipeline shows as the quiet `.noTarget` notice instead of the red error
  /// flash, and deliberately keeps out of `errors.jsonl`.
  ///
  /// Exhaustive for the same reason as `isSetupBlocker` and `diagnosticName`.
  /// `DictationSession`'s inject `catch` used to re-derive this by listing the two
  /// quiet cases in its own `switch`, which is not exhaustive over `BlurtError`:
  /// the next error that leaves the text on the clipboard (paste blocked by Secure
  /// Input, a sandboxed pasteboard denial) would have fallen through to the red
  /// flash and been reported as a fault, with nothing failing to say so.
  ///
  /// Note this classifies the error the injector *threw*. The session's own
  /// relabeling of an **untyped** injection error reuses `.targetAppLost` for its
  /// description while staying a genuine reported failure — nothing was copied
  /// there — so that path constructs `.failed(.targetAppLost)` directly rather
  /// than routing through this property. See the case's own doc above.
  var isQuietDegradation: Bool {
    switch self {
    case .noEditableTarget, .targetAppLost:
      true

    case .accessibilityPermissionMissing, .microphonePermissionMissing, .apiKeyMissing, .apiKeyRejected,
      .sttFailed, .audioCaptureFailed:
      false
    }
  }

  /// `error` itself when it is already a `BlurtError` — `.apiKeyMissing`, or
  /// `MicCapture`'s own capture failures — else `error` wrapped by `wrap`. One
  /// rule, so a typed error is never wrapped twice ("Audio capture failed:
  /// Audio capture failed: …" on the pill and in `errors.jsonl`).
  static func wrapping(_ error: any Error, as wrap: (any Error) -> Self) -> Self {
    error as? Self ?? wrap(error)
  }

  /// What a failed transcription request fails the dictation as: a refused
  /// key (`TranscriberError.credentialRejected`) is the setup blocker
  /// `.apiKeyRejected`, anything else `.sttFailed` (or itself, when already a
  /// `BlurtError`). One rule for both places a request's failure lands — key-up
  /// (`awaitUpload`) and mid-recording (`endRecordingForFailedRequest`) — so a
  /// refused key routes to its fix whichever one notices first.
  static func transcriptionFailure(_ error: any Error) -> Self {
    if case TranscriberError.credentialRejected = error {
      return .apiKeyRejected
    }
    return wrapping(error, as: Self.sttFailed(underlying:))
  }
}

extension BlurtError: LocalizedError {
  public var errorDescription: String? {
    switch self {
    case .accessibilityPermissionMissing:
      #if os(macOS)
        AccessibilitySettingsGuidance.current.missingPermissionDescription
      #else
        "Allow Blurt to use Accessibility in System Settings."
      #endif

    case .microphonePermissionMissing:
      "Allow Blurt to use the microphone in Settings."

    case .apiKeyMissing:
      "Connect to AssemblyAI in Settings to start dictating."

    case .apiKeyRejected:
      "AssemblyAI didn’t accept your API key. Check it in Settings."

    case .sttFailed(let underlying):
      "Transcription failed: \(underlying.localizedDescription)"

    case .targetAppLost:
      "The app you were using is no longer active."

    // A capture error worded for the user (`CaptureFailureWording`: the
    // engine's `MicCaptureError`, a host source's own) already names the
    // problem, so the prefix would only bury it; anything else a capture throws
    // keeps it as context.
    case .audioCaptureFailed(let underlying as any CaptureFailureWording):
      underlying.errorDescription ?? underlying.localizedDescription

    case .audioCaptureFailed(let underlying):
      "Audio capture failed: \(underlying.localizedDescription)"

    case .noEditableTarget:
      "Blurt couldn’t paste here. Your text is on the clipboard."
    }
  }
}
