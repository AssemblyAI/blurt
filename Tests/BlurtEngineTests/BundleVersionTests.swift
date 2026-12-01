import Foundation
import Testing

@testable import BlurtEngine

/// The one reader of the running bundle's version, shared by the `User-Agent`,
/// the developer-mode log, and both apps' version labels.
@Suite("Bundle version")
struct BundleVersionTests {
  @Test("the version readers return the bundle's own Info.plist values")
  func readsInfoDictionary() {
    let bundle = Bundle.main
    #expect(bundle.shortVersion == bundle.infoDictionary?["CFBundleShortVersionString"] as? String)
    #expect(bundle.buildNumber == bundle.infoDictionary?["CFBundleVersion"] as? String)
  }
}
