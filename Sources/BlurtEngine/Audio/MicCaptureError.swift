import Foundation

/// The capture-specific faults `MicCapture.start()` wraps in
/// `BlurtError.audioCaptureFailed`, whose description interpolates them into
/// the overlay's error pill — so each message must read like a sentence, not
/// the "(… error 0.)" gibberish a bare enum produces (pinned in
/// `MicCaptureFormatTests`).
///
/// Its own file rather than a tail of `MicCapture.swift` for the same two
/// reasons the meter math lives in `MicCapture+Meter.swift`: the capture actor
/// is at the lint file-length budget, and this enum is pure — unlike the
/// hardware-bound actor it serves, the coverage gate counts it, and the message
/// tests keep it green.
enum MicCaptureError: LocalizedError, CaptureFailureWording {
  /// The active audio route reported no usable input device.
  case noInputDevice
  /// The capture stack never answered: the session build or the device open
  /// outlasted `CaptureSessionRecorder.bringUpDeadline`. Core Audio stalling,
  /// not the microphone — the open touches the default output device too, and a
  /// USB interface that has stopped responding holds each call for 30 s — but
  /// "the microphone" is the word the user has for what didn't happen.
  case openStalled
  /// The recorder started but the input never confirmed real signal within
  /// `MicLiveness`'s cap — the device delivered nothing (or only digital
  /// silence) for the whole wait, so the press fails closed rather than
  /// recording an utterance the mic isn't receiving.
  ///
  /// Carries the silent device's name, because the device is usually the whole
  /// story: an aggregate whose real interface is unplugged, or a loopback like
  /// BlackHole set as the default input, records nothing while every other mic
  /// works. "The microphone didn't start" sent users hunting for a Blurt bug;
  /// naming the device points them at their audio settings. Nil when the name
  /// can't be read (the device vanished mid-press).
  case inputNeverDelivered(deviceName: String?)
  /// The capture was live and then ended on its own — the device disconnected
  /// or stopped delivering (`CaptureInterruption`). Not a failed press: the
  /// session released it, so `sentRecording` says whether what was captured
  /// before the drop went on to be transcribed. The phase it ends in says so,
  /// rather than a quiet "Pasted" that hides the lost second half.
  case captureInterrupted(CaptureInterruption, sentRecording: Bool)

  var errorDescription: String? {
    switch self {
    case .noInputDevice:
      "No microphone is available."

    case .openStalled, .inputNeverDelivered, .captureInterrupted:
      pillNotice.map { "\($0.text)." }
    }
  }

  /// What the overlay writes on the pill for this fault (`OverlayUIState.error`'s
  /// notice), or nil for one the compact "Error" pill covers. The sentence above
  /// is built from the same words, so the two can't drift apart.
  var pillNotice: PillNotice? {
    switch self {
    case .noInputDevice:
      nil

    case .openStalled:
      PillNotice(subject: "Microphone", predicate: "didn’t respond")

    case .inputNeverDelivered(let deviceName):
      if let deviceName {
        PillNotice(subject: deviceName, predicate: "isn’t sending audio")
      } else {
        PillNotice(subject: "No audio", predicate: "from the microphone")
      }

    case let .captureInterrupted(interruption, sentRecording):
      interruption.pillNotice(sentRecording: sentRecording)
    }
  }
}
