/// Types keys in the order they were pressed, whichever finger lifts first.
///
/// A key types on lift, so that a hold can open its accents and a slide can
/// cancel it. Two quick thumbs overlap, though: T down, H down, H up, T up
/// would type “ht”. Pressing a key therefore types the one still held, and
/// that key's own lift then does nothing.
package nonisolated struct KeyPressOrder: Sendable {
  /// One finger on one key, from touch down to lift.
  package struct Press: Equatable, Sendable {
    let id: Int
    package let action: KeyboardAction
  }

  /// Text picked while the key was held, in place of the key's own.
  package struct Choice: Equatable, Sendable {
    package let text: String
    /// Picked by name from the accent menu, so typed exactly as shown.
    package let isExact: Bool

    package init(text: String, isExact: Bool) {
      self.text = text
      self.isExact = isExact
    }
  }

  /// What to type for a press.
  package struct Stroke: Equatable, Sendable {
    package let action: KeyboardAction
    package let choice: Choice?
  }

  private var waiting: Press?
  private var choice: Choice?
  /// Presses typed before their finger lifted.
  private var typedEarly: Set<Int> = []
  private var lastID = 0

  package init() {
    // Nothing is held yet.
  }

  /// Text waits for its lift, and so can be overtaken. Return/Send/Search never
  /// fires early on another key's touch-down so palm grazes or overlapping
  /// touches on Return cannot insert an unintended newline.
  package static func waitsForNextKey(_ action: KeyboardAction) -> Bool {
    switch action {
    case .character, .space, .tab, .urlDomain:
      true

    default:
      false
    }
  }

  /// Keys whose legends disappear when a held Space turns the page back to letters.
  package static func leavesWithPage(_ action: KeyboardAction) -> Bool {
    switch action {
    case .character, .urlDomain:
      true

    default:
      false
    }
  }

  /// Start a press. `waits` marks a key the next press should type early.
  /// Take the previous one with `typeWaiting()` first.
  package mutating func begin(_ action: KeyboardAction, waits: Bool) -> Press {
    lastID += 1  // mutate-ok: ids are only compared for equality; counting down is as unique
    let press = Press(id: lastID, action: action)
    waiting = waits ? press : nil
    choice = nil
    return press
  }

  /// Remember the accent or flick under the finger, or nil for the key itself.
  package mutating func choose(_ newChoice: Choice?, for press: Press) {
    if waiting == press { choice = newChoice }
  }

  /// The key still held when another goes down.
  package mutating func typeWaiting() -> Stroke? {
    waiting.flatMap { typeNow($0) }
  }

  /// Type a press before its finger lifts.
  package mutating func typeNow(_ press: Press) -> Stroke? {
    guard !wasTyped(press), let stroke = end(press) else {
      return nil
    }
    typedEarly.insert(press.id)
    return stroke
  }

  /// The finger lifted. Nil when the press was already typed.
  package mutating func end(_ press: Press) -> Stroke? {
    guard typedEarly.remove(press.id) == nil else {
      return nil
    }
    guard waiting == press else {
      return Stroke(action: press.action, choice: nil)
    }
    defer { forgetWaiting() }
    return Stroke(action: press.action, choice: choice)
  }

  package func wasTyped(_ press: Press) -> Bool {
    typedEarly.contains(press.id)
  }

  /// The field changed, or a hold became a cursor drag: the next press must not type this one.
  package mutating func forgetWaiting() {
    waiting = nil
    choice = nil
  }
}
