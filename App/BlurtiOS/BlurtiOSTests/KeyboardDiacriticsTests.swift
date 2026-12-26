import BlurtiOSCore
import CoreFoundation
import Testing
import UIKit

@Suite("Accent menus")
struct KeyboardDiacriticsTests {
  private static func accents(_ key: String) -> [String] {
    KeyboardDiacritics.alternatives(for: .character(key), uppercased: false)
  }

  private static func expect(
    _ built: KeyboardDiacritics.Menu?, shows shown: [String], pitch: CGFloat, offset: CGFloat
  ) throws {
    let menu = try #require(built)
    #expect(menu.choices == shown)
    #expect(abs(menu.pitch - pitch) < 0.001, "pitch \(menu.pitch)")
    #expect(abs(menu.offset - offset) < 0.001, "offset \(menu.offset)")
  }

  @Test("A menu opens toward the middle, as wide as its room allows")
  func placement() throws {
    typealias Menu = KeyboardDiacritics.Menu
    let a = Self.accents("a")
    // Dead centre opens rightward, each choice squeezed into the half that is left.
    let centred = Menu(choices: a, center: 380, availableWidth: 760)
    try Self.expect(centred, shows: a, pitch: 380 / 11.5, offset: 181.739)
    // Too many for a phone at full size: they share the whole width.
    try Self.expect(Menu(choices: a, center: 20, availableWidth: 312), shows: a, pitch: 26, offset: 136)
    // Right of centre the menu opens leftward, with ë and é left outside e as Apple has them.
    let e = ["ę", "ė", "ē", "ẽ", "ě", "ê", "è", "e", "é", "ë"]
    let leftward = Menu(choices: Self.accents("e"), center: 282, availableWidth: 382)
    try Self.expect(leftward, shows: e, pitch: 34, offset: -85)
    // Two choices are too few to keep any outside.
    let pair = Menu(choices: ["e", "è"], center: 20, availableWidth: 312)
    try Self.expect(pair, shows: ["e", "è"], pitch: 34, offset: 17)
    // A key at the very edge keeps its whole menu on the keyboard, its own letter nearest the edge.
    let edge = Menu(choices: Self.accents("c"), center: 400, availableWidth: 400)
    try Self.expect(edge, shows: ["č", "ć", "ç", "c"], pitch: 34, offset: -68)
  }

  @Test("No menu without choices or width, and capitals keep the sharp s as SS")
  func edges() {
    #expect(KeyboardDiacritics.Menu(choices: ["a", "à"], center: 0, availableWidth: 0) == nil)
    #expect(KeyboardDiacritics.Menu(choices: ["a", "à"], center: .nan, availableWidth: 312) == nil)
    #expect(KeyboardDiacritics.Menu(choices: ["a", "à"], center: 100, availableWidth: .infinity) == nil)
    #expect(KeyboardDiacritics.Menu(choices: [], center: 20, availableWidth: 312) == nil)
    let menu = KeyboardDiacritics.Menu(choices: ["a", "à"], center: 100, availableWidth: 312)
    #expect(menu?.selection(at: .nan) == 0)
    #expect(menu?.selection(at: .infinity) == 0)
    #expect(KeyboardDiacritics.alternatives(for: .character("s"), uppercased: true) == ["S", "SS", "Ś", "Š"])
  }

  @Test("Period key offers domain TLDs in email and web search fields on the alphabetic page")
  func dotDomainAlternatives() {
    let expected = [".", ".com", ".net", ".org", ".edu", ".io"]
    for field: UIKeyboardType in [.emailAddress, .webSearch] {
      #expect(
        KeyboardDiacritics.alternatives(for: .character("."), uppercased: false, field: field, page: .alphabetic)
          == expected
      )
      #expect(
        KeyboardDiacritics.alternatives(for: .character("."), uppercased: false, field: field, page: .numeric)
          == [".", "…"]
      )
    }
    #expect(
      KeyboardDiacritics.alternatives(for: .character("."), uppercased: false, field: .default, page: .alphabetic)
        == [".", "…"]
    )
    let wide = KeyboardDiacritics.Menu(choices: expected, center: 350, availableWidth: 390)
    #expect(wide?.pitch == 58)
    let emailDot = KeyboardDiacritics.Menu(choices: expected, center: 256, availableWidth: 390)
    #expect((emailDot?.pitch ?? 0) > 40)
  }
}
