import BlurtiOSCore
import Foundation
import Testing

@Suite("Keyboard links over modal drafts")
struct AppNavigationTests {
  @Test("Link parsing matches blurt://settings and blurt://words case-insensitively")
  func linkParsing() throws {
    #expect(AppNavigation.link(for: try #require(URL(string: "blurt://settings"))) == .settings)
    #expect(AppNavigation.link(for: try #require(URL(string: "BLURT://SETTINGS"))) == .settings)
    #expect(AppNavigation.link(for: try #require(URL(string: "Blurt://Words"))) == .words)
    #expect(AppNavigation.link(for: try #require(URL(string: "blurt://terms?add=Blurt"))) == nil)
    #expect(AppNavigation.link(for: try #require(URL(string: "https://settings"))) == nil)
  }
  @Test("A changed shortcut or key term stays open until discard is confirmed")
  func wordsDraft() {
    let navigation = AppNavigation()
    #expect(!navigation.showsSettings)
    navigation.request(.words)
    navigation.hasUnsavedSheet = true
    navigation.request(.words)
    #expect(navigation.pending == nil)
    navigation.request(.settings)
    #expect(navigation.pending == .settings)
    #expect(!navigation.showsSettings)
    navigation.pending = nil
    #expect(navigation.tab == .words)
    #expect(navigation.hasUnsavedSheet)
    navigation.request(.settings)
    navigation.open(.settings)
    #expect(navigation.showsSettings)
    #expect(navigation.pending == nil)
  }

  @Test("A changed style protects both the style and the settings sheet")
  func styleDraft() {
    let navigation = AppNavigation(tab: .library)
    navigation.request(.settings)
    navigation.hasUnsavedSheet = true
    navigation.request(.settings)
    #expect(navigation.pending == nil)
    navigation.request(.words)
    #expect(navigation.pending == .words)
    #expect(navigation.showsSettings)
    #expect(navigation.tab == .library)
    navigation.open(.words)
    #expect(navigation.tab == .words)
    #expect(!navigation.showsSettings)
    #expect(navigation.pending == nil)
  }
}
