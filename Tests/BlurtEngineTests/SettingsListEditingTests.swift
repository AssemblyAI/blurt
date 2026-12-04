import Foundation
import Testing

@testable import BlurtEngine

/// The edits both apps' editors make to the stored style profiles and text
/// shortcuts: the save rule, the field caps, save-or-add by id, and remove.
@Suite("Settings list editing")
struct SettingsListEditingTests {
  @Test("a style needs both a name and instructions, blank of any whitespace counting as none")
  func styleCanSave() {
    #expect(StyleProfile.canSave(name: "Casual", instructions: "lowercase"))
    #expect(!StyleProfile.canSave(name: " \n", instructions: "lowercase"))
    #expect(!StyleProfile.canSave(name: "Casual", instructions: "\n\t "))
  }

  @Test("style fields clamp to the store's limits, whole graphemes only")
  func styleClamps() {
    let longName = String(repeating: "a", count: StyleProfileStore.nameLimit + 5)
    #expect(StyleProfileStore.clampedName(longName).count == StyleProfileStore.nameLimit)
    #expect(StyleProfileStore.clampedName("Casual") == "Casual")
    let emoji = String(repeating: "😀", count: StyleProfileStore.characterLimit)
    let clamped = StyleProfileStore.clampedInstructions(emoji)
    #expect(StyleProfileStore.instructionsLength(clamped) <= StyleProfileStore.characterLimit)
    #expect(clamped.allSatisfy { $0 == "😀" })
  }

  @Test("the editors' usage readout counts instructions in the unit the cap clamps in")
  func styleInstructionsLength() {
    // An emoji is one character but four UTF-8 bytes: the readout has to agree
    // with `clampedInstructions`, or a full field would show under 100%.
    #expect(StyleProfileStore.instructionsLength("abc") == 3)
    #expect(StyleProfileStore.instructionsLength("😀") == 4)
    let over = String(repeating: "a", count: StyleProfileStore.characterLimit + 1)
    let full = StyleProfileStore.clampedInstructions(over)
    #expect(StyleProfileStore.instructionsLength(full) == StyleProfileStore.characterLimit)
  }

  @Test("saving a style replaces the one with its id in place, or adds it at the end; remove drops it")
  func styleSaveAndRemove() {
    let store = StyleProfileStore(defaults: freshDefaults())
    let first = StyleProfile(name: "One", instructions: "a")
    let second = StyleProfile(name: "Two", instructions: "b")
    store.save(first)
    store.save(second)
    var renamed = first
    renamed.name = "Uno"
    store.save(renamed)
    #expect(store.profiles.map(\.name) == ["Uno", "Two"])
    store.remove(id: first.id)
    #expect(store.profiles.map(\.id) == [second.id])
    store.remove(id: first.id)
    #expect(store.profiles.map(\.id) == [second.id])
  }

  /// A hand-edited list can hold two profiles under one id; a save edits the
  /// first, the one an active pointer with that id selects.
  @Test("saving a style whose id two stored profiles share replaces the first of them")
  func styleSaveWithSharedID() {
    let store = StyleProfileStore(defaults: freshDefaults())
    let shared = UUID()
    store.profiles = [
      StyleProfile(id: shared, name: "Earlier", instructions: "a"),
      StyleProfile(id: shared, name: "Later", instructions: "b"),
    ]
    store.save(StyleProfile(id: shared, name: "Edited", instructions: "c"))
    #expect(store.profiles.map(\.name) == ["Edited", "Later"])
  }

  @Test("shortcut fields clamp to the store's limits")
  func shortcutClamps() {
    let trigger = String(repeating: "a", count: TextShortcutStore.triggerLimit + 1)
    #expect(TextShortcutStore.clampedTrigger(trigger).count == TextShortcutStore.triggerLimit)
    let expansion = String(repeating: "b", count: TextShortcutStore.expansionLimit + 1)
    #expect(TextShortcutStore.clampedExpansion(expansion).count == TextShortcutStore.expansionLimit)
  }

  @Test("saving a shortcut replaces in place or appends, insertFirst leads, and remove drops it")
  func shortcutSaveInsertAndRemove() {
    let store = TextShortcutStore(defaults: freshDefaults())
    let email = TextShortcut(trigger: "personal email", expansion: "me@example.com")
    let phone = TextShortcut(trigger: "my phone", expansion: "555")
    store.save(email)
    store.insertFirst(phone)
    #expect(store.shortcuts.map(\.id) == [phone.id, email.id])
    var edited = email
    edited.expansion = "you@example.com"
    store.save(edited)
    #expect(store.shortcuts.map(\.expansion) == ["555", "you@example.com"])
    store.remove(id: phone.id)
    #expect(store.shortcuts.map(\.id) == [email.id])
  }
}
