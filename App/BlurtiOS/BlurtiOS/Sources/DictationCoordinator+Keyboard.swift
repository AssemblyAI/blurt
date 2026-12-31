import BlurtAssemblyAI
import BlurtiOSCore
import Foundation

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
    #if DEBUG && targetEnvironment(simulator)
      if let raw = ProcessInfo.processInfo.environment["BLURT_DEBUG_DICTATION_ORIGIN"],
        let loopback = URL(string: raw), loopback.scheme == "http", loopback.host == "127.0.0.1"
      {
        AIConsent.grant(in: defaults)
        store.publishKeyboardAccess(
          defaults: defaults,
          microphoneGranted: microphoneAccess.isGranted,
          apiKey: apiKey,
          origin: loopback,
          credential: .init(current: KeyboardAccess.read(), replace: KeyboardAccess.replace(with:))
        )
        return
      }
    #endif
    store.publishKeyboardAccess(
      defaults: defaults,
      microphoneGranted: microphoneAccess.isGranted,
      apiKey: apiKey,
      origin: account.dictationOrigin.current ?? AssemblyAITranscriber.defaultBaseURL,
      credential: .init(current: KeyboardAccess.read(), replace: KeyboardAccess.replace(with:))
    )
  }
}
