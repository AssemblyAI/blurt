import AVFoundation

/// The AVFoundation capture session operations `WindowedAudioSource` runs on its
/// serial control queue, abstracted so unit tests can pause or fail capture
/// transitions without touching real device audio hardware.
nonisolated protocol CaptureSessionDriving: AnyObject, Sendable {
  var isRunning: Bool { get }
  var isInterrupted: Bool { get }
  var notificationObject: AnyObject? { get }

  func configure(output: AVCaptureAudioDataOutput) throws
  func startRunning()
  func stopRunning()
}
