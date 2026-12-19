/// The web browsers Blurt knows, by bundle-identifier prefix — the one list
/// behind every "is this a browser?" in the engine: the injector's AX-opaque
/// exemption (`FocusCapture.isBrowserApp`), the meeting probe's browser calls
/// (`MeetingAutoRecord.meeting`) and the Control Your Mac key's Chromium page
/// tree (`SystemVoiceCommandPerformer.beginEnhancedInterface`). Three lists
/// once, and they drifted apart.
///
/// Prefix-matched, so channel variants classify with their stable siblings
/// (`com.google.Chrome.beta`, `com.microsoft.edgemac.Beta`,
/// `com.brave.Browser.nightly`, `com.apple.SafariTechnologyPreview`). Pure, so
/// it builds on every platform and is tested without running apps.
enum BrowserCatalog {
  /// One browser family: the bundle-id prefix its channels share, and whether
  /// it is built on Chromium.
  struct Entry {
    let prefix: String
    /// Chromium browsers build a page's Accessibility tree only while
    /// `AXEnhancedUserInterface` is set on them, and tear it down when it's
    /// cleared — measured on Chrome (2026-11-03): no web area at all without
    /// it, a full one about 2.1 s after it goes on. They don't implement
    /// Electron's `AXManualAccessibility` (`-25205`).
    let isChromium: Bool
  }

  static let entries: [Entry] = [
    Entry(prefix: "com.apple.Safari", isChromium: false),  // Safari + Safari Technology Preview
    Entry(prefix: "com.google.Chrome", isChromium: true),  // Chrome + Beta/Dev/Canary
    Entry(prefix: "org.chromium.Chromium", isChromium: true),
    Entry(prefix: "com.microsoft.edgemac", isChromium: true),  // Edge + Beta/Dev/Canary
    Entry(prefix: "com.brave.Browser", isChromium: true),  // Brave + Beta/Nightly
    Entry(prefix: "com.operasoftware.Opera", isChromium: true),
    Entry(prefix: "com.vivaldi.Vivaldi", isChromium: true),
    Entry(prefix: "company.thebrowser.Browser", isChromium: true),  // Arc
    Entry(prefix: "org.mozilla.firefox", isChromium: false),
    Entry(prefix: "com.duckduckgo.macos.browser", isChromium: false),
    Entry(prefix: "com.kagi.kagimacOS", isChromium: false),  // Orion
  ]

  /// Whether `bundleID` belongs to a known browser.
  static func isBrowser(_ bundleID: String?) -> Bool {
    entry(for: bundleID) != nil
  }

  /// Whether `bundleID` belongs to a known Chromium browser (`Entry.isChromium`).
  static func isChromium(_ bundleID: String?) -> Bool {
    entry(for: bundleID)?.isChromium == true
  }

  private static func entry(for bundleID: String?) -> Entry? {
    guard let bundleID else {
      return nil
    }
    return entries.first { bundleID.hasPrefix($0.prefix) }  // mutate-ok: prefixes are disjoint (prefixesAreDistinct)
  }
}
