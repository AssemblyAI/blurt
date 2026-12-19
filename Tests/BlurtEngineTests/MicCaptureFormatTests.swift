import AVFoundation
import Foundation
import Testing

@testable import BlurtEngine

/// Pure-logic tests for `MicCapture`'s level-metering math and the capture
/// errors' user-facing wording. The recorder capture lifecycle itself needs a
/// real device and is exercised by the env-gated `MicCaptureLevelsTests` and
/// `AudioInputDevicesTests`.
@Suite("MicCapture metering & errors")
struct MicCaptureFormatTests {
  // MARK: - Capture geometry

  @Test("the geometry the recorder asks for is the one the upload math assumes")
  func captureGeometryMatchesUploadMath() throws {
    // These used to be two unlinked definitions: six literals in the recorder,
    // and `RecordingLimits.bytesPerSample`/`durationMs` independently assuming
    // mono 16-bit. Nothing failed if they drifted, and the drift is silent —
    // a stereo or 8-bit recorder halves or doubles every duration the pipeline
    // reports. The recorder now derives all three from `RecordingLimits`; this
    // pins that it still does, from the covered side of the coverage gate.
    let settings = CaptureSessionRecorder.audioSettings()

    #expect(settings[AVFormatIDKey] as? AudioFormatID == kAudioFormatLinearPCM)
    #expect(settings[AVSampleRateKey] as? Double == Double(RecordingLimits.sampleRate))
    #expect(settings[AVNumberOfChannelsKey] as? Int == 1, "durationMs assumes one channel")

    let bitDepth = try #require(settings[AVLinearPCMBitDepthKey] as? Int)
    #expect(
      bitDepth / 8 == RecordingLimits.bytesPerSample,
      "bit depth and bytesPerSample describe the same sample")

    // S16LE specifically: int, not float, and little-endian — the encoding the
    // dictation request uploads byte for byte.
    #expect(settings[AVLinearPCMIsFloatKey] as? Bool == false)
    #expect(settings[AVLinearPCMIsBigEndianKey] as? Bool == false)
  }

  // MARK: - dBFS → linear level

  @Test
  func fullScalePowerMapsToOne() {
    #expect(MicCapture.linearLevel(fromPowerDB: 0) == 1)
  }

  @Test(
    "silence at or below the meter floor maps to zero",
    arguments: [MicCapture.meterFloorDB, -80, -.infinity, .nan] as [Float])
  func silenceMapsToZero(_ powerDB: Float) {
    #expect(MicCapture.linearLevel(fromPowerDB: powerDB) == 0)
  }

  @Test
  func aboveFullScaleClampsToOne() {
    // dBFS can momentarily read above 0 on clipping input; the meter must pin
    // at full bars, not overshoot past the 0…1 range the overlay expects.
    #expect(MicCapture.linearLevel(fromPowerDB: 3) == 1)
  }

  @Test
  func midScaleMapsLinearlyInDecibels() {
    // Linear across [-50 dB, 0 dB]: halfway (-25 dB) ≈ 0.5, and louder reads higher.
    #expect(abs(MicCapture.linearLevel(fromPowerDB: -25) - 0.5) < 0.01)
    #expect(MicCapture.linearLevel(fromPowerDB: -11) > MicCapture.linearLevel(fromPowerDB: -22))
  }

  // MARK: - Error wording

  @Test
  func noInputDeviceHasHumanReadableMessage() {
    // This message reaches the overlay via BlurtError.audioCaptureFailed's
    // interpolation of the underlying error, so it must read like a sentence,
    // not the default "(… error 0.)" gibberish a bare enum produces.
    #expect(MicCaptureError.noInputDevice.errorDescription == "No microphone is available.")
  }

  @Test
  func inputNeverDeliveredNamesTheSilentDevice() {
    // The liveness gate's fail-closed outcome — same route to the pill as
    // noInputDevice above, and the same sentence requirement. Naming the device
    // is the point: a silent aggregate or loopback input is a settings problem,
    // and the name is what tells the user which setting.
    #expect(
      MicCaptureError.inputNeverDelivered(deviceName: "Aggregate Device").errorDescription
        == "Aggregate Device isn’t sending audio.")
  }

  @Test
  func inputNeverDeliveredWithoutANameStillReadsAsASentence() {
    // The device vanished before its name could be read. Together with the two
    // above, keeps MicCaptureError.swift's errorDescription fully covered.
    #expect(
      MicCaptureError.inputNeverDelivered(deviceName: nil).errorDescription
        == "No audio from the microphone.")
  }

  @Test
  func openStalledReadsAsASentence() {
    // The bring-up deadline's outcome: Core Audio never answered. Same route to
    // the pill, and the pill writes the notice out rather than a bare "Error".
    #expect(MicCaptureError.openStalled.errorDescription == "Microphone didn’t respond.")
    #expect(MicCaptureError.openStalled.pillNotice?.text == "Microphone didn’t respond")
  }

  // MARK: - A refused device input

  @Test("a missing microphone grant surfaces as the setup blocker, not a capture fault")
  func notAuthorizedInputIsTheMicrophoneBlocker() {
    // What `AVCaptureDeviceInput(device:)` throws once the grant is revoked. As a
    // generic `.audioCaptureFailed` it flashed red with "The operation couldn't
    // be completed…" and never routed the user to the permission step.
    let notAuthorized = AVError.Code.applicationIsNotAuthorizedToUseDevice.rawValue
    let refusal = NSError(domain: AVFoundationErrorDomain, code: notAuthorized)
    let mapped = CaptureSessionRecorder.inputFailure(refusal)
    #expect(mapped as? BlurtError == .microphonePermissionMissing)
    #expect(
      PipelinePhase.failed(.wrapping(mapped, as: BlurtError.audioCaptureFailed(underlying:))).setupBlocker
        == .microphonePermissionMissing)
  }

  @Test("any other refusal passes through for the session to wrap")
  func otherInputRefusalsPassThrough() {
    let busy = NSError(domain: AVFoundationErrorDomain, code: AVError.Code.deviceInUseByAnotherApplication.rawValue)
    let mapped = CaptureSessionRecorder.inputFailure(busy) as NSError
    #expect(mapped.domain == AVFoundationErrorDomain)
    #expect(mapped.code == busy.code)
  }
}
