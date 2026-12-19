import KeyboardKit
import Observation
import UIKit

/// A form can change first responder without dismissing the keyboard.
/// Only reset the user's chosen page when entering another field.
@MainActor
@Observable
final class KeyboardField {
  private(set) var document: UUID?
  private(set) var type: UIKeyboardType = .default
  var showingMenu = false
  /// The menu replaces the palette temporarily. Keep its category until
  /// the user returns to letters or leaves the field.
  var emojiCategory: Int?

  func sync(_ proxy: any UITextDocumentProxy, context: KeyboardContext, appearing: Bool = false) {
    // During a responder handoff UIKit can return nil despite the
    // nonoptional Swift declaration. Read the public getter as an object
    // so the UUID bridge cannot trap between fields.
    let getter = #selector(getter: UITextDocumentProxy.documentIdentifier)
    guard let identifier = proxy.perform(getter)?.takeUnretainedValue() as? UUID else {
      document = nil
      return
    }
    let input = proxy.keyboardType ?? .default
    let key = (proxy.returnKeyType ?? .default).keyboardType
    if context.returnKeyTypeOverride != key { context.returnKeyTypeOverride = key }
    guard appearing || document != identifier || type != input else {
      return
    }
    document = identifier
    type = input
    showingMenu = false
    emojiCategory = nil
    context.textInputType = type.keyboardTextInputType
    context.keyboardType = KeyboardLayout.openingPage(for: type)
  }
}
