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
}
