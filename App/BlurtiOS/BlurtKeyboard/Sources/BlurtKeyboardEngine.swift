import BlurtiOSCore
import CoreFoundation
import Foundation
import UIKit

/// Handles all native keyboard actions, repeat deletion, auto-capitalization,
/// double-space period insertion, spacebar cursor dragging, and input click audio.
@MainActor
final class BlurtKeyboardEngine {
  private static let doubleTapWindow: TimeInterval = 0.35
  private static let doubleSpaceWindow: TimeInterval = 1.5
  private static let cursorDragStep: CGFloat = 10

  weak var controller: UIInputViewController?
  let state: KeyboardState
  let model: BlurtiOSCore.KeyboardModel
  let field: KeyboardField

  private var deletion: BackspaceRepeat?
  private var repeatTask: Task<Void, Never>?
  private var lastShiftTap: Date?
  private var lastSpaceTap: Date?
  private var order = KeyPressOrder()
  let feedback: KeyFeedback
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
  }

  private func handleTextAction(_ action: KeyboardAction) -> Bool {
    switch action {
    case .character(let text):
      // Shift may have changed since the finger landed, when the key before this one typed.
      insertCharacter(state.page == .alphabetic ? state.keyboardCase.applied(to: text) : text)

    case .space:
      handleSpace()

    case .primary:
      handleReturn()

    case .tab:
      insertPlain("\t")

    case .urlDomain:
      insertCharacter(".com")

    default:
      return false
    }
    return true
  }

  private func handleControlAction(_ action: KeyboardAction) {
    switch action {
    case .shift:
      handleShiftTap()

    case .capsLock:
      state.keyboardCase = state.keyboardCase == .capsLocked ? .lowercased : .capsLocked

    case .page(let target):
      // A key pressed while this one was held is about to leave the screen.
      typeWaiting()
      state.page = target
      if target == .alphabetic { setPreferredKeyboardCase() }

    case .emoji:
      field.emojiCategory = 0

    case .nextKeyboard:
      controller?.advanceToNextInputMode()

    case .dismissKeyboard:
      controller?.dismissKeyboard()

    default:
      break
    }
  }

  func insertEmoji(_ symbol: String) {
    lastSpaceTap = nil
    defer { feedback.play(.input) }
    guard let proxy = model.proxy else {
      return
    }
    proxy.insertText(symbol)
    if state.keyboardCase != .capsLocked { setPreferredKeyboardCase() }
    model.hostEdited()
  }

  // MARK: - Editing helpers

  private func insertCharacter(_ text: String, isExact: Bool = false) {
    lastSpaceTap = nil
    guard let proxy = model.proxy else {
      return
    }
    model.suggestions.correct(before: text, in: proxy)
    let apostrophe = text == "'" && !isExact
    if !isExact, let smart = SmartQuotes.collapsed(text, in: proxy) {
      for _ in 0..<smart.deleteCount { proxy.deleteBackward() }
      proxy.insertText(smart.replacement)
    } else {
      proxy.insertText(isExact ? text : SmartQuotes.typed(text, in: proxy))
    }
    let isLetter = text.count == 1 && text.first?.isLetter == true
    if apostrophe, state.page != .alphabetic {
      state.page = .alphabetic
      if state.keyboardCase != .capsLocked { setPreferredKeyboardCase() }
    } else if isLetter, state.keyboardCase == .uppercased {
      state.keyboardCase = .lowercased
    } else if state.page == .alphabetic, state.keyboardCase != .capsLocked, !isLetter {
      setPreferredKeyboardCase()
    }
    model.hostEdited()
  }

  private func insertPlain(_ text: String) {
    lastSpaceTap = nil
    guard let proxy = model.proxy else {
      return
    }
    proxy.insertText(text)
    model.hostEdited()
  }

  private func handleSpace() {
    guard let proxy = model.proxy else {
      return
    }
    let now = Date()
    if model.suggestions.consumeSuggestionSpace(in: proxy) {
      lastSpaceTap = now
      if state.page != .alphabetic { state.page = .alphabetic }
      if state.keyboardCase != .capsLocked { setPreferredKeyboardCase() }
      return
    }
    if let last = lastSpaceTap, now.timeIntervalSince(last) <= Self.doubleSpaceWindow,
      KeyboardAutoCase.shouldInsertPeriodOnDoubleSpace(in: proxy)
    {
      lastSpaceTap = nil
      proxy.deleteBackward()
      proxy.insertText(". ")
      if state.page != .alphabetic { state.page = .alphabetic }
      if state.keyboardCase != .capsLocked { setPreferredKeyboardCase() }
      model.hostEdited()
      return
    }
    lastSpaceTap = now
    model.suggestions.correct(before: " ", in: proxy)
    proxy.insertText(" ")
    if state.page != .alphabetic { state.page = .alphabetic }
    if state.keyboardCase != .capsLocked { setPreferredKeyboardCase() }
    model.hostEdited()
  }

  private func handleReturn() {
    lastSpaceTap = nil
    guard let proxy = model.proxy, model.refreshReturnKey(in: proxy) else {
      return
    }
    model.suggestions.correct(before: "\n", in: proxy)
    proxy.insertText("\n")
    if state.page != .alphabetic { state.page = .alphabetic }
    if state.keyboardCase != .capsLocked { setPreferredKeyboardCase() }
    model.hostEdited()
  }

  private func handleShiftTap() {
    let now = Date()
    // A sentence starts with Shift already lit. The first tap turns it
    // off, but the second tap must still lock it.
    if let last = lastShiftTap, now.timeIntervalSince(last) <= Self.doubleTapWindow {
      state.keyboardCase = .capsLocked
      lastShiftTap = nil
      return
    }
    lastShiftTap = now
    switch state.keyboardCase {
    case .lowercased:
      state.keyboardCase = .uppercased

    case .uppercased, .capsLocked:
      state.keyboardCase = .lowercased
    }
  }

  // MARK: - Backspace repeat

  private func beginBackspace() {
    lastSpaceTap = nil
    stopRepeat()
    deletion = field.document.map(BackspaceRepeat.init)
    guard let proxy = model.proxy else {
      return
    }
    model.suggestions.willDelete(in: proxy)
    proxy.deleteBackward()
    if state.keyboardCase != .capsLocked { setPreferredKeyboardCase() }
    model.hostEdited()
    model.suggestions.didDelete()
    startBackspaceRepeat()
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
      if state.keyboardCase != .capsLocked { setPreferredKeyboardCase() }
    }
  }

  private func endBackspace() {
    stopRepeat()
    let hold = deletion
    deletion = nil
    if let hold, hold.hasRepeated, model.isOnScreen, hold.document == field.document {
      model.hostEdited()
      model.suggestions.didDelete()
    }
  }

  func resetGestures() {
    stopRepeat()
    order.forgetWaiting()
    model.suggestions.cancelSpace()
    deletion = nil
    lastSpaceTap = nil
    lastShiftTap = nil
    state.isSpacebarDragging = false
    spacebarDragRemainder = 0
    state.gestureResetID &+= 1
  }

  private func stopRepeat() {
    repeatTask?.cancel()
    repeatTask = nil
  }
}

extension BlurtKeyboardEngine {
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
    if state.keyboardCase != .capsLocked { setPreferredKeyboardCase() }
  }
}

// MARK: - Presses

extension BlurtKeyboardEngine {
  /// A finger went down. The key still held, if any, types first.
  func press(_ action: KeyboardAction) -> KeyPressOrder.Press {
    let page = state.page
    typeWaiting()
    if action != .shift { lastShiftTap = nil }
    if action == .space { model.suggestions.prepareSpace() }
    if action == .backspace { beginBackspace() }
    let press = order.begin(action, waits: waitsForNextKey(action))
    // The held key turned the page (Space on the numbers), taking this key
    // with it. Type what the finger landed on.
    if state.page != page, action != .backspace, let stroke = order.typeNow(press) { perform(stroke) }
    // Last, so neither sound nor haptic can hold up the text.
    feedback.play(KeyClick(action))
    return press
  }

  func release(_ press: KeyPressOrder.Press) {
    if press.action == .backspace { endBackspace() }
    if let stroke = order.end(press) { perform(stroke) }
  }

  func cancel(_ press: KeyPressOrder.Press) {
    if press.action == .backspace { endBackspace() }
    if order.end(press) != nil, press.action == .space { model.suggestions.cancelSpace() }
  }

  /// VoiceOver's activation: one press with no hold.
  func tap(_ action: KeyboardAction) {
    release(press(action))
  }

  /// The accent or flick under the finger, typed in place of the key itself.
  func choose(_ choice: KeyPressOrder.Choice?, for press: KeyPressOrder.Press) {
    order.choose(choice, for: press)
  }

  /// A key typed early must not open its accents or drag the cursor.
  func canHold(_ press: KeyPressOrder.Press) -> Bool {
    !order.wasTyped(press)
  }

  /// Text waits for its lift, and so can be overtaken. Shift can too while it
  /// is off: pressed before a letter, it capitalizes that letter. With Shift
  /// already lit, holding it must not turn it off under the letter.
  private func waitsForNextKey(_ action: KeyboardAction) -> Bool {
    switch action {
    case .character, .space, .tab, .primary, .urlDomain:
      true

    case .shift:
      state.keyboardCase == .lowercased

    default:
      false
    }
  }

  private func typeWaiting() {
    if let stroke = order.typeWaiting() { perform(stroke) }
  }

  private func perform(_ stroke: KeyPressOrder.Stroke) {
    if let choice = stroke.choice {
      insertCharacter(choice.text, isExact: choice.isExact)
    } else if !handleTextAction(stroke.action) {
      handleControlAction(stroke.action)
    }
  }
}
