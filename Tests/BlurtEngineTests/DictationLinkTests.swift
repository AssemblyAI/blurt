import Foundation
import Testing

@testable import BlurtEngine

/// `blurt://dictate?style=…` (`DictationLink`): which style a link names, and
/// the style a press made from it resolves (`PressStyle.Source.style`).
@Suite("DictationLink")
struct DictationLinkTests {
  private let defaults = freshDefaults()
  private let casual = StyleProfile(name: "Casual", instructions: "keep it breezy")
  private let formal = StyleProfile(name: "Formal", instructions: "no contractions")

  private func resolve(_ link: String) throws -> Result<DictationLink, DictationLink.Failure> {
    DictationLink.resolve(try #require(URL(string: link)), profiles: [casual, formal])
  }

  @Test("a style is found by name, ignoring case and surrounding spaces")
  func byName() throws {
    #expect(try resolve("blurt://dictate?style=Casual") == .success(DictationLink(styleID: casual.id.uuidString)))
    #expect(try resolve("blurt://dictate?style=%20formal%20") == .success(DictationLink(styleID: formal.id.uuidString)))
    #expect(try resolve("BLURT://Dictate?Style=CASUAL") == .success(DictationLink(styleID: casual.id.uuidString)))
  }

  @Test("The first style parameter and first matching profile win")
  func repeatedStyle() throws {
    let url = try #require(URL(string: "blurt://dictate?style=Formal&style=Casual"))
    let duplicate = StyleProfile(name: "FORMAL", instructions: "different")
    let link = DictationLink.resolve(url, profiles: [casual, formal, duplicate])
    #expect(link == .success(DictationLink(styleID: formal.id.uuidString)))
  }

  @Test("a style is found by id, in either case")
  func byID() throws {
    let lower = formal.id.uuidString.lowercased()
    #expect(try resolve("blurt://dictate?style=\(lower)") == .success(DictationLink(styleID: formal.id.uuidString)))
  }

  @Test("default names the base styling; no style takes the main window's selection")
  func defaultAndNone() throws {
    #expect(try resolve("blurt://dictate?style=Default") == .success(DictationLink(styleID: "default")))
    #expect(try resolve("blurt://dictate") == .success(DictationLink(styleID: nil)))
    #expect(try resolve("blurt://dictate?style=%20") == .success(DictationLink(styleID: nil)))
    // Only an explicit query picks a style, even when the base URL has one.
    let base = try #require(URL(string: "blurt://dictate?style=Formal"))
    let link = try #require(URL(string: "#start", relativeTo: base))
    #expect(DictationLink.resolve(link, profiles: [formal]) == .success(DictationLink(styleID: nil)))
  }

  @Test("a style of the user's named Default wins over the base styling")
  func userDefaultWins() throws {
    let mine = StyleProfile(name: "Default", instructions: "mine")
    let url = try #require(URL(string: "blurt://dictate?style=default"))
    #expect(DictationLink.resolve(url, profiles: [mine]) == .success(DictationLink(styleID: mine.id.uuidString)))
  }

  @Test("a style that matches none is refused, never dictated in another")
  func unknownStyle() throws {
    #expect(try resolve("blurt://dictate?style=Pirate") == .failure(.unknownStyle("Pirate")))
    let gone = UUID().uuidString
    #expect(try resolve("blurt://dictate?style=\(gone)") == .failure(.unknownStyle(gone)))
  }

  @Test("only blurt://dictate is a dictation link; a file is no link at all")
  func otherLinks() throws {
    #expect(try resolve("blurt://start") == .failure(.notADictationLink))
    #expect(try resolve("https://dictate?style=Casual") == .failure(.notADictationLink))
    #expect(DictationLink.isLink(try #require(URL(string: "blurt://dictate"))))
    #expect(!DictationLink.isLink(URL(filePath: "/tmp/memo.m4a")))
  }

  @Test("only a link that just brought Blurt to the front hands focus back")
  func tookFocus() {
    #expect(DictationLink.tookFocus(activeFor: .milliseconds(80)))
    #expect(!DictationLink.tookFocus(activeFor: .seconds(1)))
    #expect(!DictationLink.tookFocus(activeFor: .seconds(5)))
    #expect(!DictationLink.tookFocus(activeFor: nil))
  }

  @Test("a press in a link's style is made in that style, never moving the selection")
  func pressInStyle() {
    let store = StyleProfileStore(defaults: defaults)
    store.profiles = [casual, formal]
    store.activate(formal)
    #expect(
      PressStyle(source: .style(id: casual.id.uuidString), defaults: defaults)
        == PressStyle(instructions: "keep it breezy", name: "Casual", rewrite: .smart))
    #expect(
      PressStyle(source: .style(id: StyleProfileStore.defaultStyleID), defaults: defaults)
        == PressStyle(instructions: nil, name: nil, rewrite: .smart))
    // Deleted since the link resolved: the main window's selection, as for a key.
    #expect(PressStyle(source: .style(id: UUID().uuidString), defaults: defaults).name == "Formal")
    #expect(store.profile(for: nil) == formal)
  }
}
