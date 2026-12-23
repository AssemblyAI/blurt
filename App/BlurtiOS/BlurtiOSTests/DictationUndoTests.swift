import Foundation
import Testing

@testable import BlurtiOSCore

@MainActor
@Suite("Undo the last keyboard dictation", .serialized)
struct DictationUndoTests {
  enum Change: CaseIterable {
    case document, selection, before, after, truncated, secure, missing
  }

  private let rig = KeyboardRig(store: .scratch())

  @Test("Dictating into an empty field enables Return until Undo clears it")
  func automaticReturn() {
    rig.proxy.enablesReturnKeyAutomatically = true
    rig.model.contextChanged()
    #expect(!rig.model.isReturnKeyEnabled)
    rig.model.insertDictation("Hello.", into: rig.proxy)
    #expect(rig.model.isReturnKeyEnabled)
    rig.model.undoDictation()
    #expect(!rig.model.isReturnKeyEnabled)
  }

  @Test("No edit is offered when the field already has the dictated punctuation")
  func noInsertion() {
    rig.proxy.after = "."
    rig.model.insertDictation(".", into: rig.proxy)
    #expect(!rig.model.canUndoDictation)
    #expect(rig.proxy.before.isEmpty)
  }

  @Test("An unchanged cursor keeps Undo through host callbacks, including after a voice note insertion")
  func unchanged() {
    let field = rig.proxy
    field.textContentType = .blurtVoiceNote
    field.before = "Send"
    field.after = "tomorrow."
    rig.model.insertDictation("café ☕️", into: field)
    #expect(field.before == "Send café ☕️ ")
    rig.model.contextChanged()
    #expect(rig.model.canUndoDictation)
    rig.model.undoDictation()
    #expect(field.before == "Send")
    #expect(field.after == "tomorrow.")
    #expect(!rig.model.canUndoDictation)
  }

  @Test("A stale tap cannot remove text even before iOS announces a cursor or field change", arguments: Change.allCases)
  func revalidate(_ change: Change) {
    let field = rig.proxy
    field.before = "Hello"
    rig.model.insertDictation("there.", into: field)
    #expect(rig.model.canUndoDictation)
    switch change {
    case .document:
      field.documentIdentifier = UUID()

    case .selection:
      field.selected = "later"

    case .before:
      field.before = "Goodbye there."

    case .after:
      field.after = "More"

    case .truncated:
      field.before = "ere."

    case .secure:
      field.isSecureTextEntry = true

    case .missing:
      rig.model.proxyOverride = nil
    }
    let expected = field.before
    rig.model.undoDictation()
    #expect(field.before == expected)
    #expect(!rig.model.canUndoDictation)
  }

  @Test("Moving away, typing, starting over or leaving the keyboard retires the edit")
  func invalidation() {
    let model = rig.model
    let field = rig.proxy
    model.insertDictation("One.", into: field)
    field.after = "Two."
    model.contextChanged()
    field.after = ""
    model.contextChanged()
    #expect(!model.canUndoDictation)
    model.insertDictation("Two.", into: field)
    model.hostEdited()
    #expect(!model.canUndoDictation)
    model.insertDictation("Three.", into: field)
    model.disappeared()
    #expect(!model.canUndoDictation)
    model.appeared()
    model.insertDictation("Four.", into: field)
    model.tapMic()
    #expect(!model.canUndoDictation)
    model.detach()
  }

  @Test(
    "A keyboard dictation fits the live selection and the text after it",
    arguments: [
      ("today", ".", "tomorrow.", "We can meet tomorrow."),
      ("before", " Monday.", "after.", "We can meet after Monday."),
      ("around ", "5 pm.", "just before.", "We can meet just before 5 pm."),
      ("today.", " Call me.", "next week.", "We can meet next week. Call me."),
    ])
  func replacement(selected: String, following: String, text: String, expected: String) {
    rig.proxy.before = "We can meet "
    rig.proxy.selected = selected
    rig.proxy.after = following
    rig.model.insertDictation(text, into: rig.proxy)
    #expect(rig.proxy.selected == nil)
    #expect(rig.proxy.before + rig.proxy.after == expected)
    #expect(rig.model.canUndoDictation)
    rig.model.undoDictation()
    #expect(rig.proxy.before == "We can meet " + selected)
    #expect(rig.proxy.after == following)
    #expect(!rig.model.canUndoDictation)
  }

  @Test("A password field supplies neither edge for spacing")
  func secureInsertion() {
    rig.proxy.isSecureTextEntry = true
    rig.proxy.before = "a"
    rig.proxy.after = "b"
    rig.model.insertDictation("word.", into: rig.proxy)
    #expect(rig.proxy.before == "aword.")
    #expect(!rig.model.canUndoDictation)
  }
}
