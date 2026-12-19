import AVFoundation
import BlurtAssemblyAI
import BlurtiOSCore

extension DictationCoordinator {
  /// Enabling the keyboard alone never opens a listening window.
  func grantKeyboardConsent() {
    AIConsent.grant(in: defaults)
    publishKeyboardAccess()
  }

  /// The account owns both the sign-in session and the saved key. Only
  /// restart onboarding once it has actually disconnected.
  func resetSetup() async -> String? {
    if let failure = await account.signOut() {
      return failure.inlineText
    }
    guard !apiKey.hasAPIKey, account.status == .signedOut else {
      return "Blurt couldn’t remove the saved key. Try again."
    }
    turnSessionOff()
    needsFullAccess = false
    needsConsent = false
    needsKey = false
    defaults.removeObject(forKey: SetupProgress.finishedKey)
    defaults.removeObject(forKey: AIConsent.defaultsKey)
    publishKeyboardAccess()
    return nil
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
