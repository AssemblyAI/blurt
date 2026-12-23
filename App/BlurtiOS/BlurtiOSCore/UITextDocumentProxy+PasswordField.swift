package import UIKit

extension UITextContentType {
  /// Only the note editor owns its draft. It can combine several dictations before saving.
  package static let blurtVoiceNote = UITextContentType(rawValue: "com.assemblyai.blurt.voice-note")
}

extension UITextDocumentProxy {
  var isVoiceNote: Bool { textContentType.flatMap(\.self) == .blurtVoiceNote }

  /// Whether the field the keyboard is attached to holds a password: secure
  /// text entry, or a content type that says so. iOS hands a secure-entry
  /// field to the system keyboard, so the content type is the case a
  /// third-party keyboard actually meets — a sign-up form's or a web page's
  /// password box that doesn't mask. Both traits are optional requirements,
  /// hence the flattening (`flatMap(\.self)`).
  package var isPasswordField: Bool {
    if isSecureTextEntry == true {
      return true
    }
    guard let type = textContentType.flatMap(\.self) else {
      return false
    }
    return type == .password || type == .newPassword
  }
}
