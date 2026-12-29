import BlurtiOSCore
import CoreFoundation
import UIKit

/// Continuous gesture handlers on `BlurtKeyboardEngine`: spacebar cursor dragging
/// and accelerating Backspace hold-repeat.
extension BlurtKeyboardEngine {
  private static let cursorDragStep: CGFloat = 6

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
    refreshCaseAfterEdit()
  }

  func beginBackspace() {
    lastSpaceTap = nil
    stopRepeat()
    deletion = field.document.map(BackspaceRepeat.init)
    guard let proxy = model.proxy else {
      return
    }
    if !model.suggestions.willDelete(in: proxy) { proxy.deleteBackward() }
    refreshCaseAfterEdit()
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

  func stopRepeat() {
    repeatTask?.cancel()
    repeatTask = nil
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
      refreshCaseAfterEdit()
    }
  }
}
