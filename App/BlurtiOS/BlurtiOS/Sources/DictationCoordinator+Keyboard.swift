import BlurtAssemblyAI
import BlurtiOSCore

extension DictationCoordinator {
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
      microphoneGranted: microphoneAccess.isGranted,
      apiKey: apiKey,
      origin: account.dictationOrigin.current ?? AssemblyAITranscriber.defaultBaseURL,
      credential: .init(current: KeyboardAccess.read(), replace: KeyboardAccess.replace(with:))
    )
  }
}
