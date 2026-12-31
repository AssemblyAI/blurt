import CryptoKit
import Foundation
import UIKit

/// A compact, privacy-preserving snapshot of the text field the user was
/// dictating into when the keyboard went away. UIKit keeps `documentIdentifier`
/// stable across an in-app keyboard dismiss/reopen, but rotates it whenever the
/// host app backgrounds (screen lock, Auto-Lock, app switch) and returns —
/// often disconnecting the keyboard before `NSExtensionHostDidEnterBackground`
/// is delivered.
///
/// The surrounding text is SHA-256 hashed so no user text from another app is
/// ever persisted to App Group defaults.
nonisolated struct FieldFingerprint: Codable, Equatable {
  let hasText: Bool
  let contextHash: Data
  let keyboardType: Int
  let returnKeyType: Int
  let autocapitalizationType: Int
  let autocorrectionType: Int
  let enablesReturnKeyAutomatically: Bool
  let textContentType: String?

  @MainActor
  init(proxy: any UITextDocumentProxy) {
    let before = proxy.documentContextBeforeInput ?? ""
    let after = proxy.documentContextAfterInput ?? ""
    let selected = proxy.selectedText ?? ""
    var hasher = SHA256()
    hasher.update(data: Data(before.utf8))
    hasher.update(data: Data([0]))
    hasher.update(data: Data(after.utf8))
    hasher.update(data: Data([0]))
    hasher.update(data: Data(selected.utf8))
    hasText = proxy.hasText
    contextHash = Data(hasher.finalize())
    keyboardType = (proxy.keyboardType ?? .default).rawValue
    returnKeyType = (proxy.returnKeyType ?? .default).rawValue
    autocapitalizationType = (proxy.autocapitalizationType ?? .sentences).rawValue
    autocorrectionType = (proxy.autocorrectionType ?? .default).rawValue
    enablesReturnKeyAutomatically = proxy.enablesReturnKeyAutomatically == true
    textContentType = proxy.textContentType.flatMap(\.self)?.rawValue
  }
}
