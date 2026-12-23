package import Foundation

/// A new recorder for each explicit press. A finished or cancelled recorder
/// must release the microphone even when the host dismisses the keyboard.
@MainActor
package protocol KeyboardRecorder: AnyObject {
  func start(_ receive: @escaping @MainActor (Data, Double) -> Void, failed: @escaping @MainActor () -> Void)
  func stop()
}
