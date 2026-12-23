import BlurtiOSCore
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

  func sync(_ proxy: any UITextDocumentProxy, state: KeyboardState, appearing: Bool = false) {
    // During a responder handoff UIKit can return nil despite the
    // nonoptional Swift declaration. Read the public getter as an object
    // so the UUID bridge cannot trap between fields.
    let getter = #selector(getter: (any UITextDocumentProxy).documentIdentifier)
    guard let identifier = unsafe proxy.perform(getter)?.takeUnretainedValue() as? UUID else {
      document = nil
      return
    }
    let input = proxy.keyboardType ?? .default
    let key = KeyboardReturnKey(uiReturnKeyType: proxy.returnKeyType ?? .default)
    if state.returnKey != key { state.returnKey = key }
    guard appearing || document != identifier || type != input else {
      return
    }
    document = identifier
    type = input
    showingMenu = false
    emojiCategory = nil
    state.fieldType = type
    state.page = KeyboardLayoutSpec.openingPage(for: type)
  }
}
