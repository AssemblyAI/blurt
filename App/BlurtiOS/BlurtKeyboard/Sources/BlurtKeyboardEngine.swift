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
  private static let cursorDragStep: CGFloat = 10

  weak var controller: UIInputViewController?
  let state: KeyboardState
  let model: BlurtiOSCore.KeyboardModel
  let field: KeyboardField

  var deletion: BackspaceRepeat?
  private var repeatTask: Task<Void, Never>?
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
    if state.keyboardCase != .capsLocked { setPreferredKeyboardCase() } else { recordContextSnapshot() }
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

  func beginSpacebarDrag() {
    lastSpaceTap = nil
    model.suggestions.cancelSpace()
    state.isSpacebarDragging = true
    spacebarDragRemainder = 0
    order.forgetWaiting()
    feedback.tap()
  }

  func updateSpacebarDrag(deltaX: CGFloat) {
    guard state.isSpacebarDragging, let proxy = model.proxy else {
      return
    }
    spacebarDragRemainder += deltaX
    let steps = Int(spacebarDragRemainder / Self.cursorDragStep)
    guard steps != 0 else {
      return
    }
    spacebarDragRemainder -= CGFloat(steps) * Self.cursorDragStep
    proxy.adjustTextPosition(byCharacterOffset: steps)
  }

  func endSpacebarDrag() {
    guard state.isSpacebarDragging else {
      return
    }
    state.isSpacebarDragging = false
    spacebarDragRemainder = 0
    model.contextChanged()
    if state.keyboardCase != .capsLocked { setPreferredKeyboardCase() } else { recordContextSnapshot() }
  }

  func recordContextSnapshot() {
    lastContextSnapshot = model.proxy.map(KeyboardAutoCase.ContextSnapshot.init)
  }

  func switchPage(to target: KeyboardPage) {
    state.page = target
    if target == .alphabetic, state.keyboardCase != .capsLocked {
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
      state.keyboardCase = .uppercased

    case .uppercased:
      lastShiftTap = now
      state.keyboardCase = .lowercased

    case .capsLocked:
      lastShiftTap = nil
      state.keyboardCase = .lowercased
    }
  }

  func beginBackspace() {
    lastSpaceTap = nil
    stopRepeat()
    deletion = field.document.map(BackspaceRepeat.init)
    guard let proxy = model.proxy else {
      return
    }
    model.suggestions.willDelete(in: proxy)
    proxy.deleteBackward()
    if state.keyboardCase != .capsLocked { setPreferredKeyboardCase() } else { recordContextSnapshot() }
    model.hostEdited()
    model.suggestions.didDelete()
    startBackspaceRepeat()
  }

  func endBackspace() {
    stopRepeat()
    let hold = deletion
    deletion = nil
    if let hold, hold.hasRepeated, model.isOnScreen, hold.document == field.document {
      model.hostEdited()
      model.suggestions.didDelete()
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
      if state.keyboardCase != .capsLocked { setPreferredKeyboardCase() } else { recordContextSnapshot() }
      return
    }
    if let last = lastSpaceTap, now.timeIntervalSince(last) <= Self.doubleSpaceWindow,
      KeyboardAutoCase.shouldInsertPeriodOnDoubleSpace(in: proxy)
    {
      lastSpaceTap = nil
      proxy.deleteBackward()
      proxy.insertText(". ")
      if state.page != .alphabetic { switchPage(to: .alphabetic) }
      if state.keyboardCase != .capsLocked { setPreferredKeyboardCase() } else { recordContextSnapshot() }
      model.hostEdited()
      return
    }
    lastSpaceTap = now
    model.suggestions.correct(before: " ", in: proxy)
    proxy.insertText(" ")
    if state.page != .alphabetic { switchPage(to: .alphabetic) }
    if state.keyboardCase != .capsLocked { setPreferredKeyboardCase() } else { recordContextSnapshot() }
    model.hostEdited()
  }

  private func startBackspaceRepeat() {
    let delay = Duration.seconds(BackspaceRepeat.delay + BackspaceRepeat.interval)
    let interval = Duration.seconds(BackspaceRepeat.interval)
    repeatTask = Task { [weak self] in
      try? await Task.sleep(for: delay)
      while !Task.isCancelled {
        guard let self else {
          return
        }
        tickBackspace()
        try? await Task.sleep(for: interval)
      }
    }
  }

  private func tickBackspace() {
    guard model.isOnScreen, let document = field.document, deletion?.document == document,
      let proxy = model.proxy
    else {
      stopRepeat()
      deletion = nil
      return
    }
    guard proxy.hasText || proxy.documentContextBeforeInput?.isEmpty == false || proxy.selectedText?.isEmpty == false
    else {
      stopRepeat()
      return
    }
    // Keep the typing row in place until release, without leaving stale actions tappable.
    if deletion?.hasRepeated == false { model.suggestions.reset(forRepeatedDelete: true) }
    let deleted = deletion?.tick(in: proxy) { count in
      for _ in 0..<count { proxy.deleteBackward() }
    }
    if deleted == true {
      model.refreshReturnKey(in: proxy)
      feedback.play(.delete)
      if state.keyboardCase != .capsLocked { setPreferredKeyboardCase() } else { recordContextSnapshot() }
    }
  }

  private func stopRepeat() {
    repeatTask?.cancel()
    repeatTask = nil
  }
}
