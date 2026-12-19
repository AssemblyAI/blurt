import Testing

@testable import BlurtEngine

/// Pins the one browser list (`BrowserCatalog`) behind the injector's
/// AX-opaque exemption (see `FocusCapture.isAXOpaqueApp`), the meeting probe's
/// browser calls and the Control Your Mac key's Chromium page tree. A known
/// browser pastes even when the focused element exposes no editable AX signal,
/// because web content is routinely opaque (Chromium's lazy accessibility tree,
/// `contenteditable` composers like ChatGPT's) — "no signal" there means "AX
/// can't see the field," not "no field."
@Suite("BrowserCatalog")
struct BrowserCatalogTests {
  @Test(
    "known browser bundle IDs classify as browsers",
    arguments: [
      "com.apple.Safari",
      "com.google.Chrome",
      "org.chromium.Chromium",
      "com.microsoft.edgemac",
      "com.brave.Browser",
      "com.operasoftware.Opera",
      "com.vivaldi.Vivaldi",
      "company.thebrowser.Browser",
      "org.mozilla.firefox",
      "com.duckduckgo.macos.browser",
      "com.kagi.kagimacOS",
    ])
  func knownBrowsers(bundleID: String) {
    #expect(BrowserCatalog.isBrowser(bundleID))
  }

  @Test(
    "channel variants classify with their stable siblings (prefix match)",
    arguments: [
      "com.apple.SafariTechnologyPreview",
      "com.google.Chrome.beta",
      "com.google.Chrome.canary",
      "com.microsoft.edgemac.Dev",
      "com.brave.Browser.nightly",
    ])
  func channelVariants(bundleID: String) {
    #expect(BrowserCatalog.isBrowser(bundleID))
  }

  @Test(
    "non-browser apps are not browsers — they keep the copy-don't-beep fallback",
    arguments: [
      "com.apple.finder",
      "com.apple.TextEdit",
      "com.apple.dt.Xcode",
      "com.microsoft.VSCode",  // Electron: exempted by isElectronApp, not here
      "com.googlecode.iterm2",  // "com.google" lookalike must not prefix-match
    ])
  func nonBrowsers(bundleID: String) {
    #expect(!BrowserCatalog.isBrowser(bundleID))
    #expect(!BrowserCatalog.isChromium(bundleID))
  }

  @Test("a nil bundle ID is neither a browser nor Chromium")
  func nilBundleID() {
    #expect(!BrowserCatalog.isBrowser(nil))
    #expect(!BrowserCatalog.isChromium(nil))
  }

  @Test(
    "Chromium browsers and their channels are Chromium",
    arguments: [
      "com.google.Chrome",
      "com.google.Chrome.dev",
      "org.chromium.Chromium",
      "com.microsoft.edgemac",
      "com.microsoft.edgemac.Beta",
      "com.brave.Browser",
      "com.brave.Browser.beta",
      "company.thebrowser.Browser",
      "com.vivaldi.Vivaldi",
      "com.operasoftware.Opera",
    ])
  func chromiumBrowsers(bundleID: String) {
    #expect(BrowserCatalog.isChromium(bundleID))
  }

  @Test(
    "WebKit and Gecko browsers are browsers but not Chromium",
    arguments: [
      "com.apple.Safari",
      "com.apple.SafariTechnologyPreview",
      "org.mozilla.firefox",
      "com.duckduckgo.macos.browser",
      "com.kagi.kagimacOS",
    ])
  func nonChromiumBrowsers(bundleID: String) {
    #expect(BrowserCatalog.isBrowser(bundleID))
    #expect(!BrowserCatalog.isChromium(bundleID))
  }

  @Test("No browser prefix overlaps another, so a bundle ID matches at most one family")
  func prefixesAreDistinct() {
    let prefixes = BrowserCatalog.entries.map(\.prefix)
    for prefix in prefixes {
      #expect(prefixes.filter { prefix.hasPrefix($0) } == [prefix])
    }
  }
}
