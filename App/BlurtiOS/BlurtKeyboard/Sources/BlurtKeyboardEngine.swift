import BlurtiOSCore
import CoreFoundation
import Foundation
import UIKit

/// Handles all native keyboard actions, repeat deletion, auto-capitalization,
/// double-space period insertion, spacebar cursor dragging, and input click audio.
@MainActor
final class BlurtKeyboardEngine {
  struct HeldShiftPress {
    let press: KeyPressOrder.Press
    var typed: Bool
  }

  struct HeldPagePress {
    let press: KeyPressOrder.Press
    let returnPage: KeyboardPage
    var typed: Bool
  }

  private static let doubleTapWindow: TimeInterval = 0.35
  private static let doubleSpaceWindow: TimeInterval = 1.5

  weak var controller: UIInputViewController?
  let state: KeyboardState
  let model: BlurtiOSCore.KeyboardModel
  let field: KeyboardField

  var deletion: BackspaceRepeat?
  var repeatTask: Task<Void, Never>?
  var lastShiftTap: Date?
  var lastSpaceTap: Date?
  var order = KeyPressOrder()
  var heldShiftPress: HeldShiftPress?
  var heldPagePress: HeldPagePress?
  private var lastContextSnapshot: KeyboardAutoCase.ContextSnapshot?
  let feedback: KeyFeedback
  lazy var touches = KeyboardTouchCoordinator(engine: self)
  var spacebarDragRemainder: CGFloat = 0

  init(state: KeyboardState, model: BlurtiOSCore.KeyboardModel, field: KeyboardField) {
    self.state = state
    self.model = model
    self.field = field
    feedback = KeyFeedback(model: model)
  }

  func setPreferredKeyboardCase() {
    guard let proxy = model.proxy else {
      return
    }
    state.keyboardCase = KeyboardAutoCase.preferredCase(for: proxy)
    recordContextSnapshot()
  }

  /// Refreshes Shift when switching fields, appearing, or when the host moves
  /// the cursor or modifies text (e.g. Send clearing the field), while leaving
  /// a manual Shift tap intact when an async `textDidChange` echoes our own edit.
  func syncCaseForContextChange(force: Bool) {
    guard let proxy = model.proxy else {
      lastContextSnapshot = nil
      return
    }
    let snapshot = KeyboardAutoCase.ContextSnapshot(proxy: proxy)
    if force {
      lastContextSnapshot = snapshot
      state.keyboardCase = KeyboardAutoCase.preferredCase(for: proxy)
      return
    }
    guard snapshot != lastContextSnapshot else {
      return
    }
    lastContextSnapshot = snapshot
    if state.keyboardCase != .capsLocked {
      state.keyboardCase = KeyboardAutoCase.preferredCase(for: proxy)
    }
  }

  func chooseSuggestion(_ word: String, capsLocked: Bool) {
    guard let proxy = model.proxy, model.suggestions.choose(word, in: proxy, capsLocked: capsLocked) else {
      return
    }
    lastSpaceTap = nil
    feedback.play(.input)
    model.refreshReturnKey(in: proxy)
    if !capsLocked { setPreferredKeyboardCase() } else { recordContextSnapshot() }
  }

  func insertEmoji(_ symbol: String) {
    lastSpaceTap = nil
    defer { feedback.play(.input) }
    guard let proxy = model.proxy else {
      return
    }
    proxy.insertText(symbol)
    refreshCaseAfterEdit()
    model.hostEdited()
  }

  func resetGestures() {
    stopRepeat()
    order.forgetWaiting()
    model.suggestions.cancelSpace()
    deletion = nil
    heldShiftPress = nil
    heldPagePress = nil
    lastSpaceTap = nil
    lastShiftTap = nil
    state.isSpacebarDragging = false
    spacebarDragRemainder = 0
    state.gestureResetID &+= 1
  }

  /// Re-reads automatic Shift after an edit, leaving Caps Lock on.
  func refreshCaseAfterEdit() {
    if state.keyboardCase != .capsLocked { setPreferredKeyboardCase() } else { recordContextSnapshot() }
  }

  func recordContextSnapshot() {
    lastContextSnapshot = model.proxy.map(KeyboardAutoCase.ContextSnapshot.init)
  }

  func switchPage(to target: KeyboardPage) {
    state.page = target
    if target == .alphabetic {
      setPreferredKeyboardCase()
    }
    touches.clearTypedHighlights()
  }

  func noteChordTyped() {
    if heldShiftPress != nil { heldShiftPress?.typed = true }
    if heldPagePress != nil { heldPagePress?.typed = true }
  }

  func handleShiftTap() {
    let now = Date()
    // A sentence starts with Shift already lit. The first tap turns it
    // off, but the second tap must still lock it.
    if let last = lastShiftTap, now.timeIntervalSince(last) <= Self.doubleTapWindow {
      state.keyboardCase = .capsLocked
      lastShiftTap = nil
      return
    }
    switch state.keyboardCase {
    case .lowercased:
      lastShiftTap = now
      state.pressShift()

    case .uppercased:
      lastShiftTap = now
      state.keyboardCase = .lowercased

    case .capsLocked:
      lastShiftTap = nil
      state.keyboardCase = .lowercased
    }
  }

  func handleSpace() {
    guard let proxy = model.proxy else {
      return
    }
    noteChordTyped()
    let now = Date()
    if model.suggestions.consumeSuggestionSpace(in: proxy) {
      lastSpaceTap = now
      if state.page != .alphabetic { switchPage(to: .alphabetic) }
      refreshCaseAfterEdit()
      return
    }
    if let last = lastSpaceTap, now.timeIntervalSince(last) <= Self.doubleSpaceWindow,
      KeyboardAutoCase.shouldInsertPeriodOnDoubleSpace(in: proxy)
    {
      lastSpaceTap = nil
      proxy.deleteBackward()
      proxy.insertText(". ")
      if state.page != .alphabetic { switchPage(to: .alphabetic) }
      refreshCaseAfterEdit()
      model.hostEdited()
      return
    }
    lastSpaceTap = now
    model.suggestions.correct(before: " ", in: proxy)
    proxy.insertText(" ")
    if state.page != .alphabetic { switchPage(to: .alphabetic) }
    refreshCaseAfterEdit()
    model.hostEdited()
  }
}
