public import Foundation
import Security

/// Reads and writes a single string or data payload as a generic-password
/// keychain item. `service`/`account` are injectable so tests can use an
/// isolated namespace.
public struct KeychainStore: Sendable {
  /// Why a read produced no value. Collapsing these to a bare `nil` is unsafe for
  /// any caller that *memoizes* the answer: `errSecItemNotFound` is a durable fact
  /// ("nothing saved"), while a locked keychain or a denied ACL prompt is a
  /// transient failure that must not be cached as "nothing saved".
  package enum ReadResult: Sendable, Equatable {
    /// The item is absent, or present but empty / not valid UTF-8 — a durable
    /// "there is no usable value here".
    case absent
    /// The stored value.
    case value(String)
    /// The read itself failed, so whether a value exists is unknown. Seen when the
    /// login keychain is locked, when the user denies the "wants to use your
    /// confidential information" ACL prompt, or when the item's ACL needs
    /// re-approval after the app is re-signed.
    case unavailable(OSStatus)
  }

  /// Accessibility policy applied when writing a keychain item.
  public enum Accessibility: Sendable {
    /// System default accessibility.
    case `default`
    /// Accessible only while unlocked on this device (`kSecAttrAccessibleWhenUnlockedThisDeviceOnly`).
    case whenUnlockedThisDeviceOnly

    var secAttrValue: CFString? {
      switch self {
      case .default:
        nil

      case .whenUnlockedThisDeviceOnly:
        kSecAttrAccessibleWhenUnlockedThisDeviceOnly
      }
    }
  }

  private enum RawRead {
    case absent
    case data(Data)
    case unavailable(OSStatus)
  }

  package let service: String
  package let account: String
  package let accessGroup: String?
  package let accessibility: Accessibility

  public init(
    service: String,
    account: String,
    accessGroup: String? = nil,
    accessibility: Accessibility = .default
  ) {
    self.service = service
    self.account = account
    self.accessGroup = accessGroup
    self.accessibility = accessibility
  }

  // periphery:ignore - public for the iOS app (App/BlurtiOS), which the Mac scan doesn't index.
  /// Reads the raw bytes stored for this item, returning `nil` when absent or unreadable.
  public func readData() -> Data? {
    if case .data(let data) = readRaw() {
      return data
    }
    return nil
  }

  /// Stores raw `data`, or deletes the item when `data` is `nil` or empty.
  @discardableResult
  public func writeData(_ data: Data?) -> Bool {
    guard let data, !data.isEmpty else {
      let status = SecItemDelete(baseQuery() as CFDictionary)
      return status == errSecSuccess || status == errSecItemNotFound
    }

    switch update(data) {
    case errSecSuccess:
      return true

    case errSecItemNotFound:
      break

    default:
      return false
    }

    let addQuery = baseQuery().merging(valueAttributes(data)) { _, new in new }
    switch SecItemAdd(addQuery as CFDictionary, nil) {
    case errSecSuccess:
      return true

    // Update-then-add is not atomic: a concurrent writer can insert the item
    // between our two calls. The item exists now, so store our value with a
    // second update instead of reporting a failed save for a key that's there.
    case errSecDuplicateItem:
      return update(data) == errSecSuccess

    default:
      return false
    }
  }

  /// Reads the item, distinguishing "nothing saved" from "couldn't read it".
  package func read() -> ReadResult {
    switch readRaw() {
    case .data(let data):
      guard let key = String(data: data, encoding: .utf8), !key.isEmpty else {
        return .absent
      }
      return .value(key)

    case .absent:
      return .absent

    case .unavailable(let status):
      return .unavailable(status)
    }
  }

  private func readRaw() -> RawRead {
    var query = baseQuery()
    query[kSecReturnData as String] = true
    query[kSecMatchLimit as String] = kSecMatchLimitOne

    var item: CFTypeRef?
    let status = unsafe SecItemCopyMatching(query as CFDictionary, &item)
    switch status {
    case errSecSuccess:
      guard let data = item as? Data, !data.isEmpty else {
        return .absent
      }
      return .data(data)

    case errSecItemNotFound:
      return .absent

    default:
      return .unavailable(status)
    }
  }

  /// Stores `value` (trimmed). Passing `nil` or an empty/whitespace string
  /// deletes the stored value. Returns `true` on success.
  @discardableResult
  package func write(_ value: String?) -> Bool {
    writeData(value.trimmedNonEmpty().map { Data($0.utf8) })
  }

  /// The single definition of the value-update write, shared by the first-try
  /// update and the lost-the-add-race retry so their attributes can't drift.
  private func update(_ data: Data) -> OSStatus {
    SecItemUpdate(
      baseQuery() as CFDictionary,
      valueAttributes(data) as CFDictionary
    )
  }

  private func valueAttributes(_ data: Data) -> [String: Any] {
    var attributes: [String: Any] = [kSecValueData as String: data]
    if let accessible = accessibility.secAttrValue {
      attributes[kSecAttrAccessible as String] = accessible
    }
    return attributes
  }

  private func baseQuery() -> [String: Any] {
    var query: [String: Any] = [
      kSecClass as String: kSecClassGenericPassword,
      kSecAttrService as String: service,
      kSecAttrAccount as String: account,
    ]
    if let accessGroup {
      query[kSecAttrAccessGroup as String] = accessGroup
    }
    return query
  }
}
