import Foundation
import UIKit

@testable import BlurtiOSCore

/// A host text field the model can type into, remembering what it did.
final class FakeProxy: NSObject, UITextDocumentProxy {
  var before = ""
  var after = ""
  var selected: String?
  var autocapitalizationType: UITextAutocapitalizationType = .sentences
  var keyboardType: UIKeyboardType = .default
  var returnKeyType: UIReturnKeyType = .default
  var enablesReturnKeyAutomatically = false
  var autocorrectionType: UITextAutocorrectionType = .default
  var smartQuotesType: UITextSmartQuotesType = .default
  var smartDashesType: UITextSmartDashesType = .default
  var isSecureTextEntry = false
  var textContentType: UITextContentType?

  var hidesEmptyContext = false
  var documentContextBeforeInput: String? { hidesEmptyContext && before.isEmpty ? nil : before }
  var documentContextAfterInput: String? { hidesEmptyContext && after.isEmpty ? nil : after }
  var selectedText: String? { selected }
  var documentInputMode: UITextInputMode? { nil }
  var documentIdentifier = UUID()
  var hasText: Bool { !before.isEmpty || !after.isEmpty }

  func insertText(_ text: String) {
    if let selected, !selected.isEmpty {
      self.selected = nil
    }
    before += text
  }

  func backspace(with bar: KeyboardSuggestions) {
    if !bar.willDelete(in: self) {
      deleteBackward()
    }
    bar.typed(in: self, terms: [])
    bar.didDelete()
  }

  func deleteBackward() { _ = before.popLast() }
  func adjustTextPosition(byCharacterOffset _: Int) {
    // Nothing to move: the fake field has no caret apart from the end of `before`.
  }

  func setMarkedText(_: String, selectedRange _: NSRange) {
    // Nothing to mark: the keyboard under test never marks text.
  }

  func unmarkText() {
    // Nothing to unmark: no text is ever marked.
  }
}
