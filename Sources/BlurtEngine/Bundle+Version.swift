public import Foundation

extension Bundle {
  /// `CFBundleShortVersionString`, the marketing version (`0.1.54`): the one
  /// the update check compares against GitHub's release tags. Nil in a bundle
  /// with no version, which in practice means `swift test`.
  public var shortVersion: String? {
    object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String
  }

  /// `CFBundleVersion`, the build counter, for the labels that show it beside
  /// `shortVersion`.
  public var buildNumber: String? {
    object(forInfoDictionaryKey: "CFBundleVersion") as? String
  }
}
