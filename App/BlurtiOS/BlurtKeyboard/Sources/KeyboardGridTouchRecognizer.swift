import UIKit.UIGestureRecognizerSubclass

/// Zero-delay multi-touch recognizer for `KeyboardTouchView`.
final class KeyboardGridTouchRecognizer: ImmediateTouchRecognizer {
  enum Event {
    case began(ObjectIdentifier, CGPoint, CGSize)
    case moved(ObjectIdentifier, CGPoint, CGSize)
    case ended(ObjectIdentifier, CGPoint, CGSize)
    case cancelled(ObjectIdentifier)
  }

  var onEvent: ((Event) -> Void)?

  private var activeTouches: [ObjectIdentifier: UITouch] = [:]

  override func touchesBegan(_ touches: Set<UITouch>, with event: UIEvent) {
    super.touchesBegan(touches, with: event)
    let size = view?.bounds.size ?? .zero
    var accepted = false
    for touch in touches {
      let id = ObjectIdentifier(touch)
      guard activeTouches[id] == nil else {
        continue
      }
      activeTouches[id] = touch
      accepted = true
      onEvent?(.began(id, touch.location(in: view), size))
    }
    if accepted {
      state = activeTouches.count == 1 ? .began : .changed
    }
  }

  override func touchesMoved(_ touches: Set<UITouch>, with event: UIEvent) {
    super.touchesMoved(touches, with: event)
    let size = view?.bounds.size ?? .zero
    var moved = false
    for touch in touches {
      let id = ObjectIdentifier(touch)
      guard activeTouches[id] != nil else {
        continue
      }
      moved = true
      onEvent?(.moved(id, touch.location(in: view), size))
    }
    if moved {
      state = .changed
    }
  }

  override func touchesEnded(_ touches: Set<UITouch>, with event: UIEvent) {
    super.touchesEnded(touches, with: event)
    let size = view?.bounds.size ?? .zero
    var ended = false
    for touch in touches {
      let id = ObjectIdentifier(touch)
      guard activeTouches.removeValue(forKey: id) != nil else {
        continue
      }
      ended = true
      onEvent?(.ended(id, touch.location(in: view), size))
    }
    if ended {
      state = activeTouches.isEmpty ? .ended : .changed
    }
  }

  override func touchesCancelled(_ touches: Set<UITouch>, with event: UIEvent) {
    super.touchesCancelled(touches, with: event)
    var cancelled = false
    for touch in touches {
      let id = ObjectIdentifier(touch)
      guard activeTouches.removeValue(forKey: id) != nil else {
        continue
      }
      cancelled = true
      onEvent?(.cancelled(id))
    }
    if cancelled {
      state = activeTouches.isEmpty ? .cancelled : .changed
    }
  }

  override func reset() {
    let remaining = Array(activeTouches.keys)
    activeTouches.removeAll()
    for id in remaining {
      onEvent?(.cancelled(id))
    }
    super.reset()
  }
}
