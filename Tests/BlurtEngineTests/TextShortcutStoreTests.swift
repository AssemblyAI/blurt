import Foundation
import Testing

@testable import BlurtEngine

@Suite("TextShortcutStore")
struct TextShortcutStoreTests {
  @Test("an untouched install has no shortcuts")
  func unsetIsEmpty() {
    #expect(TextShortcutStore(defaults: freshDefaults()).shortcuts.isEmpty)
  }

  @Test("shortcuts round-trip through defaults, in order")
  func roundTrip() {
    let store = TextShortcutStore(defaults: freshDefaults())
    let written = [
      TextShortcut(trigger: "personal email", expansion: "me@example.com"),
      TextShortcut(trigger: "personal github", expansion: "https://github.com/me"),
    ]
    store.shortcuts = written
    #expect(store.shortcuts == written)
  }

  @Test("normalization trims, drops blanks, and dedupes triggers case-insensitively")
  func normalization() {
    let store = TextShortcutStore(defaults: freshDefaults())
    store.shortcuts = [
      TextShortcut(trigger: "  personal email ", expansion: " me@example.com\n"),
      TextShortcut(trigger: "Personal Email", expansion: "other@example.com"),
      TextShortcut(trigger: "   ", expansion: "orphan"),
      TextShortcut(trigger: "empty", expansion: "  "),
    ]
    #expect(store.shortcuts.map(\.trigger) == ["personal email"])
    #expect(store.shortcuts.map(\.expansion) == ["me@example.com"])
  }

  /// The expander can't tell these apart, so keeping both would leave one of
  /// them silently unreachable.
  @Test("dedupe treats triggers that differ only in separators as one phrase")
  func dedupeBySeparatorlessKey() {
    let store = TextShortcutStore(defaults: freshDefaults())
    store.shortcuts = [
      TextShortcut(trigger: "personal email", expansion: "a@example.com"),
      TextShortcut(trigger: "Personal-Email", expansion: "b@example.com"),
      TextShortcut(trigger: "personalemail", expansion: "c@example.com"),
      TextShortcut(trigger: "...", expansion: "unmatchable"),
    ]
    #expect(store.shortcuts.map(\.expansion) == ["a@example.com"])
    #expect(TextShortcut.matchKey(for: "Cal.com") == TextShortcut.matchKey(for: "cal com"))
  }

  @Test("editing excludes only the current row from the reserved phrases")
  func otherKeys() {
    let first = TextShortcut(trigger: "My Email", expansion: "work")
    let second = TextShortcut(trigger: "My Home", expansion: "home")
    let shortcuts = [first, second]
    #expect(first.otherKeys(in: shortcuts) == ["myhome"])
    let draft = TextShortcut(trigger: "My-Email", expansion: "personal")
    #expect(draft.otherKeys(in: shortcuts) == ["myemail", "myhome"])
  }

  @Test("a shortcut needs a usable phrase no other shortcut holds, and a replacement")
  func canSave() {
    let taken: Set = [TextShortcut.matchKey(for: "my email")]
    #expect(TextShortcut.canSave(trigger: "home", expansion: "1 Main St", otherKeys: taken))
    #expect(!TextShortcut.canSave(trigger: "...", expansion: "1 Main St", otherKeys: taken))
    #expect(!TextShortcut.canSave(trigger: "home", expansion: " \n", otherKeys: taken))
    #expect(!TextShortcut.canSave(trigger: "My-Email", expansion: "me@example.com", otherKeys: taken))
    #expect(TextShortcut.isTaken("My-Email", by: taken))
    #expect(!TextShortcut.isTaken("...", by: taken))
    #expect(!TextShortcut.isTaken("home", by: taken))
  }

  @Test("a list past the limit keeps exactly the first shortcutLimit shortcuts")
  func capsAtLimit() {
    let limit = TextShortcutStore.shortcutLimit
    let written = (0...limit).map { TextShortcut(trigger: "phrase \($0)", expansion: "text \($0)") }
    let kept = TextShortcutStore.normalized(written)
    #expect(kept.count == limit)
    #expect(kept == Array(written.prefix(limit)))
  }

  @Test("an undecodable slot reads as no shortcuts")
  func corrupt() {
    let defaults = freshDefaults()
    defaults.set("not json", forKey: TextShortcutStore.defaultsKey)
    #expect(TextShortcutStore(defaults: defaults).shortcuts.isEmpty)
  }
}
