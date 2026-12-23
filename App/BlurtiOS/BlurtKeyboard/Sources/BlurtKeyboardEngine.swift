import BlurtiOSCore
import CoreFoundation
import Foundation
import UIKit

/// Handles all native keyboard actions, repeat deletion, auto-capitalization,
/// double-space period insertion, spacebar cursor dragging, and input click audio.
@MainActor
final class BlurtKeyboardEngine {
  private static let doubleTapWindow: TimeInterval = 0.35
  private static let cursorDragStep: CGFloat = 10

  weak var controller: UIInputViewController?
  let state: KeyboardState
  let model: BlurtiOSCore.KeyboardModel
  let field: KeyboardField

  private var deletion: BackspaceRepeat?
  private var repeatTask: Task<Void, Never>?
  private var lastShiftTap: Date?
  private var lastSpaceTap: Date?
  private lazy var haptic = UIImpactFeedbackGenerator(style: .light)
  var spacebarDragRemainder: CGFloat = 0

  init(state: KeyboardState, model: BlurtiOSCore.KeyboardModel, field: KeyboardField) {
    self.state = state
    self.model = model
    self.field = field
  }

  func playClick() {
    UIDevice.current.playInputClick()
    playHaptic()
  }

  private func playHaptic() {
    if model.store.hapticFeedback { haptic.impactOccurred() }
  }

  func setPreferredKeyboardCase() {
    guard let proxy = model.proxy else {
      return
    }
    state.keyboardCase = KeyboardAutoCase.preferredCase(for: proxy)
  }

  func press(_ action: KeyboardAction) {
    if action != .shift { lastShiftTap = nil }
    playClick()
    if action == .space { model.suggestions.prepareSpace() }
    if action == .backspace {
      beginBackspace()
    }
  }

  func release(_ action: KeyboardAction, overrideText: String? = nil) {
    if action == .backspace {
      endBackspace()
      return
    }
    if let overrideText {
      insertCharacter(overrideText, explicitAlternative: true)
      return
    }
    if handleTextAction(action) {
      return
    }
    handleControlAction(action)
  }

  private func handleTextAction(_ action: KeyboardAction) -> Bool {
    switch action {
    case .character(let text):
      insertCharacter(text)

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

  func cancel(_ action: KeyboardAction) {
    if action == .space { model.suggestions.cancelSpace() }
    if action == .backspace {
      endBackspace()
    }
  }

  func insertEmoji(_ symbol: String) {
    playClick()
    guard let proxy = model.proxy else {
      return
    }
    proxy.insertText(symbol)
    model.hostEdited()
  }

  // MARK: - Editing helpers

  private func insertCharacter(_ text: String, explicitAlternative: Bool = false) {
    lastSpaceTap = nil
    guard let proxy = model.proxy else {
      return
    }
    model.suggestions.correct(before: text, in: proxy)
    let contraction = text == "'" && !explicitAlternative && proxy.documentContextBeforeInput?.last?.isLetter == true
    let smart = contraction && proxy.smartQuotesType != .no && (proxy.keyboardType ?? .default) == .default
    proxy.insertText(smart ? "’" : text)
    if contraction, state.page != .alphabetic {
      state.page = .alphabetic
      if state.keyboardCase != .capsLocked { setPreferredKeyboardCase() }
    } else if state.page == .alphabetic {
      if state.keyboardCase == .uppercased {
        state.keyboardCase = .lowercased
      } else if state.keyboardCase != .capsLocked {
        setPreferredKeyboardCase()
      }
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
    if let last = lastSpaceTap, now.timeIntervalSince(last) <= Self.doubleTapWindow,
      KeyboardAutoCase.shouldInsertPeriodOnDoubleSpace(before: proxy.documentContextBeforeInput)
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
    let delayNanos = UInt64((BackspaceRepeat.delay + BackspaceRepeat.interval) * 1_000_000_000)
    let intervalNanos = UInt64(BackspaceRepeat.interval * 1_000_000_000)
    repeatTask = Task { [weak self] in
      try? await Task.sleep(nanoseconds: delayNanos)
      while !Task.isCancelled {
        guard let self else {
          return
        }
        tickBackspace()
        try? await Task.sleep(nanoseconds: intervalNanos)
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
    // Keep the typing row in place until release, without leaving stale actions tappable.
    if deletion?.hasRepeated == false { model.suggestions.reset(forRepeatedDelete: true) }
    let deleted = deletion?.tick(in: proxy) { count in
      for _ in 0..<count { proxy.deleteBackward() }
    }
    if deleted == true {
      model.refreshReturnKey(in: proxy)
      playClick()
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
    model.suggestions.cancelSpace()
    deletion = nil
    lastSpaceTap = nil
    lastShiftTap = nil
    state.isSpacebarDragging = false
    spacebarDragRemainder = 0
  }

  private func stopRepeat() {
    repeatTask?.cancel()
    repeatTask = nil
  }
}

extension BlurtKeyboardEngine {
  func beginSpacebarDrag() {
    model.suggestions.cancelSpace()
    state.isSpacebarDragging = true
    spacebarDragRemainder = 0
    playHaptic()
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
