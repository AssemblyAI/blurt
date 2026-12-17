import AVFoundation
import BlurtAssemblyAI
import BlurtEngine
import BlurtiOSCore
import Foundation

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
    store.remove(forKey: KeyboardPreferences.key)
    guard AIConsent.isGranted(in: defaults),
      AVAudioApplication.shared.recordPermission == .granted,
      !apiKey.isKeyRejected, let key = apiKey.current, !key.isEmpty
    else {
      _ = KeyboardAccess.replace(with: nil)
      return
    }
    let origin = account.dictationOrigin.current ?? AssemblyAITranscriber.defaultBaseURL
    if KeyboardAccess.replace(with: KeyboardAccess(key: key, origin: origin)) {
      let soundKey = SoundPackStore.defaultsKey
      store.defaults.set(defaults.string(forKey: soundKey), forKey: soundKey)
      store.write(KeyboardPreferences(defaults: defaults), forKey: KeyboardPreferences.key)
    }
  }
}
