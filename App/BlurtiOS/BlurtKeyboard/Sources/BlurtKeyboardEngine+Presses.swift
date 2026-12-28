import BlurtiOSCore
import UIKit

// MARK: - Presses and action execution

extension BlurtKeyboardEngine {
  /// A finger went down. The key still held, if any, types first.
  func press(_ action: KeyboardAction) -> KeyPressOrder.Press {
    if action != .backspace, deletion != nil { endBackspace() }
    let page = state.page
    typeWaiting()
    if action != .shift { lastShiftTap = nil }
    if action == .space { model.suggestions.prepareSpace() }
    if action == .backspace { beginBackspace() }
    let press: KeyPressOrder.Press
    switch action {
    case .shift:
      let previousCase = state.keyboardCase
      handleShiftTap()
      press = order.begin(action, waits: false)
      _ = order.typeNow(press)
      if state.keyboardCase == .uppercased || previousCase == .uppercased {
        heldShiftPress = HeldShiftPress(press: press, typed: false)
      }

    case .page(let target):
      let returnPage = state.page
      switchPage(to: target)
      press = order.begin(action, waits: false)
      _ = order.typeNow(press)
      heldPagePress = HeldPagePress(press: press, returnPage: returnPage, typed: false)

    default:
      press = order.begin(action, waits: waitsForNextKey(action))
      // The held key turned the page (Space on the numbers), taking this key
      // with it. Type what the finger landed on.
      if state.page != page, action != .backspace, let stroke = order.typeNow(press) { perform(stroke) }
    }
    // Last, so neither sound nor haptic can hold up the text.
    feedback.play(KeyClick(action))
    return press
  }

  func release(_ press: KeyPressOrder.Press) {
    if press.action == .backspace { endBackspace() }
    if let stroke = order.end(press) { perform(stroke) }
    finishHeldModifiers(for: press)
  }

  func cancel(_ press: KeyPressOrder.Press) {
    if press.action == .backspace { endBackspace() }
    if order.end(press) != nil, press.action == .space { model.suggestions.cancelSpace() }
    finishHeldModifiers(for: press)
  }

  /// Moves a held touch onto another character key (adjacent-key slide, Shift→letter, or `123`→symbol).
  func retarget(_ press: KeyPressOrder.Press, to action: KeyboardAction) -> KeyPressOrder.Press {
    let wasHeldShift = heldShiftPress?.press == press
    let wasHeldPage = heldPagePress?.press == press
    let returnPage = heldPagePress?.returnPage
    _ = order.end(press)
    let replacement = order.begin(action, waits: waitsForNextKey(action))
    if wasHeldShift {
      if state.keyboardCase == .lowercased { state.pressShift() }
      heldShiftPress = HeldShiftPress(press: replacement, typed: true)
    }
    if wasHeldPage, let returnPage {
      heldPagePress = HeldPagePress(press: replacement, returnPage: returnPage, typed: true)
    }
    return replacement
  }

  func wasTyped(_ press: KeyPressOrder.Press) -> Bool {
    order.wasTyped(press)
  }

  func canRetargetModifier(_ press: KeyPressOrder.Press) -> Bool {
    heldShiftPress?.press == press || heldPagePress?.press == press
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

  private func finishHeldModifiers(for press: KeyPressOrder.Press) {
    if let held = heldShiftPress, held.press == press {
      heldShiftPress = nil
      if held.typed, state.keyboardCase == .uppercased { setPreferredKeyboardCase() }
    }
    if let held = heldPagePress, held.press == press {
      heldPagePress = nil
      if held.typed, state.page != held.returnPage { switchPage(to: held.returnPage) }
    }
  }

  /// Text waits for its lift, and so can be overtaken.
  private func waitsForNextKey(_ action: KeyboardAction) -> Bool {
    switch action {
    case .character, .space, .tab, .primary, .urlDomain:
      true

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
      typeWaiting()
      switchPage(to: target)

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

  private func insertCharacter(_ text: String, isExact: Bool = false) {
    lastSpaceTap = nil
    guard let proxy = model.proxy else {
      return
    }
    noteChordTyped()
    let separator = (text == "\"" && !isExact) ? SmartQuotes.typed(text, in: proxy) : text
    model.suggestions.correct(before: separator, in: proxy)
    let apostrophe = text == "'" && !isExact
    if !isExact, let smart = SmartQuotes.collapsed(text, in: proxy) {
      for _ in 0..<smart.deleteCount { proxy.deleteBackward() }
      proxy.insertText(smart.replacement)
    } else {
      proxy.insertText(isExact ? text : SmartQuotes.typed(text, in: proxy))
    }
    let isLetter = text.count == 1 && text.first?.isLetter == true
    if apostrophe, state.page != .alphabetic {
      switchPage(to: .alphabetic)
    } else if isLetter, state.keyboardCase == .uppercased, heldShiftPress == nil {
      state.keyboardCase = .lowercased
    } else if state.page == .alphabetic, state.keyboardCase != .capsLocked, !isLetter, heldShiftPress == nil {
      setPreferredKeyboardCase()
    }
    recordContextSnapshot()
    model.hostEdited()
  }

  private func insertPlain(_ text: String) {
    lastSpaceTap = nil
    guard let proxy = model.proxy else {
      return
    }
    noteChordTyped()
    proxy.insertText(text)
    recordContextSnapshot()
    model.hostEdited()
  }

  private func handleReturn() {
    lastSpaceTap = nil
    guard let proxy = model.proxy, model.refreshReturnKey(in: proxy) else {
      return
    }
    noteChordTyped()
    model.suggestions.correct(before: "\n", in: proxy)
    proxy.insertText("\n")
    if state.page != .alphabetic { switchPage(to: .alphabetic) }
    refreshCaseAfterEdit()
    model.hostEdited()
  }
}
