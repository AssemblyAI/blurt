import BlurtEngine
package import Foundation

/// Only the short-lived dictation credential is shared for a signed-in account.
/// The refresh token and the account store stay in the app. No secrets in
/// defaults, URLs, the web view or the keyboard's configuration files.
package nonisolated struct KeyboardAccess: Codable, Equatable, Sendable {
  private static let keychain = KeychainStore(
    service: "Blurt.Keyboard.Dictation",
    account: "dictation",
    accessGroup: BlurtShared.appGroup,
    accessibility: .whenUnlockedThisDeviceOnly
  )

  package let key: String
  package let origin: URL
  let consent: Int

  package init(key: String, origin: URL) {
    self.key = key
    self.origin = origin
    consent = AIConsent.version
  }

  package static func read() -> Self? {
    guard let data = keychain.readData(),
      let access = try? JSONDecoder().decode(Self.self, from: data),
      access.consent == AIConsent.version, access.origin.scheme == "https", !access.key.isEmpty
    else {
      return nil
    }
    return access
  }

  package static func replace(with access: Self?) -> Bool {
    guard let access else {
      return keychain.writeData(nil)
    }
    guard let data = try? JSONEncoder().encode(access) else {
      return keychain.writeData(nil)
    }
    return keychain.writeData(data)
  }
}
