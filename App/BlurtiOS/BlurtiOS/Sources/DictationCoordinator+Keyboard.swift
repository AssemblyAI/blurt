import AVFoundation
import BlurtAssemblyAI
import BlurtiOSCore

extension DictationCoordinator {
  /// Enabling the keyboard alone never opens a listening window.
  func grantKeyboardConsent() {
    AIConsent.grant(in: defaults)
    publishKeyboardAccess()
  }

  /// Publish after consent and on departure, including changes made in
  /// Settings. The keyboard must never see the sign-in refresh credential.
  func publishKeyboardAccess() {
    guard sharesKeyboardAccess else {
      return
    }
    store.publishKeyboardAccess(
      defaults: defaults,
      microphoneGranted: AVAudioApplication.shared.recordPermission == .granted,
      apiKey: apiKey,
      origin: account.dictationOrigin.current ?? AssemblyAITranscriber.defaultBaseURL,
      replace: KeyboardAccess.replace(with:)
    )
  }
}
