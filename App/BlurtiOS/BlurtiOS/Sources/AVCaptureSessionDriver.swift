import AVFoundation
import Foundation

/// The device capture session backing `WindowedAudioSource`.
nonisolated final class AVCaptureSessionDriver: CaptureSessionDriving, @unchecked Sendable {
  private let session = AVCaptureSession()

  var isRunning: Bool { session.isRunning }
  var isInterrupted: Bool { session.isInterrupted }
  var notificationObject: AnyObject? { session }

  func configure(output: AVCaptureAudioDataOutput) throws {
    session.beginConfiguration()
    defer { session.commitConfiguration() }
    session.automaticallyConfiguresApplicationAudioSession = false
    if session.inputs.isEmpty {
      guard let device = AVCaptureDevice.default(for: .audio) else {
        throw ListeningSourceFailure.noInputDevice
      }
      let input: AVCaptureDeviceInput
      do {
        input = try AVCaptureDeviceInput(device: device)
      } catch {
        throw configureFailed(code: (error as NSError).code)
      }
      guard session.canAddInput(input) else {
        throw configureFailed(code: 0)
      }
      session.addInput(input)
    }
    if session.outputs.isEmpty {
      guard session.canAddOutput(output) else {
        throw configureFailed(code: 0)
      }
      session.addOutput(output)
    }
  }

  func startRunning() {
    session.startRunning()
  }

  func stopRunning() {
    session.stopRunning()
  }

  private func configureFailed(code: Int) -> ListeningSourceFailure {
    WindowedAudioSource.log.error("capture configure failed code=\(code)")
    return .configureFailed(code: code)
  }
}
