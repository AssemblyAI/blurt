package import Foundation
import Security

/// Only the short-lived dictation credential is shared for a signed-in account.
/// The refresh token and the account store stay in the app. No secrets in
/// defaults, URLs, the web view or the keyboard's configuration files.
package nonisolated struct KeyboardAccess: Codable, Equatable, Sendable {
  private static var query: [String: Any] {
    [
      kSecClass as String: kSecClassGenericPassword,
      kSecAttrAccessGroup as String: BlurtShared.appGroup,
      kSecAttrService as String: "Blurt.Keyboard.Dictation",
      kSecAttrAccount as String: "dictation",
    ]
  }

  package let key: String
  package let origin: URL
  let consent: Int

  package init(key: String, origin: URL) {
    self.key = key
    self.origin = origin
    consent = AIConsent.version
  }

  package static func read() -> Self? {
    var request = query
    request[kSecReturnData as String] = true
    var item: CFTypeRef?
    guard unsafe SecItemCopyMatching(request as CFDictionary, &item) == errSecSuccess,
      let data = item as? Data, let access = try? JSONDecoder().decode(Self.self, from: data),
      access.consent == AIConsent.version, access.origin.scheme == "https", !access.key.isEmpty
    else {
      return nil
    }
    return access
  }

  package static func replace(with access: Self?) -> Bool {
    guard let access else {
      let status = SecItemDelete(query as CFDictionary)
      return status == errSecSuccess || status == errSecItemNotFound
    }
    guard let data = try? JSONEncoder().encode(access) else {
      return false
    }
    let attributes: [String: Any] = [
      kSecValueData as String: data,
      kSecAttrAccessible as String: kSecAttrAccessibleWhenUnlockedThisDeviceOnly,
    ]
    let result = SecItemUpdate(query as CFDictionary, attributes as CFDictionary)
    if result == errSecItemNotFound {
      switch SecItemAdd(query.merging(attributes) { _, new in new } as CFDictionary, nil) {
      case errSecSuccess:
        return true

      case errSecDuplicateItem:
        return SecItemUpdate(query as CFDictionary, attributes as CFDictionary) == errSecSuccess

      default:
        return false
      }
    }
    return result == errSecSuccess
  }
}
