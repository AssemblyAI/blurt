import BlurtiOSCore
import CoreFoundation
import CoreGraphics

/// Coordinates multi-touch key presses, slide-to-adjacent-key correction,
/// Shift / `123` slide-to-type, diacritic callouts, iPad downward flicks,
/// Backspace slide-off cancellation, and Spacebar cursor dragging on `BlurtKeyRows`.
@MainActor
final class KeyboardTouchCoordinator {
  struct TrackedTouch {
    var slot: KeyboardHitTest.KeySlot
    var target: KeyboardHitTest.Target
    var press: KeyPressOrder.Press
    var startPoint: CGPoint
    var lastX: CGFloat
    var canSlideToCharacters: Bool
    var isSpacebarDragging = false
    var menu: KeyboardDiacritics.Menu?
    var menuOriginX: CGFloat = 0
    var selectedDiacriticIndex = 0
    var flicked = false
    var longPressTask: Task<Void, Never>?
  }

  static let flickThreshold: CGFloat = 18
  static let spaceMoveCancelThreshold: CGFloat = 18
  static let slideEdgeMargin: CGFloat = 24
  static let backspaceSlop: CGFloat = 24
  static let primarySlop: CGFloat = 10
  static let modifierSlop: CGFloat = 36

  let touchState = KeyboardTouchState()
  var layoutSize: CGSize = .zero

  weak var engine: BlurtKeyboardEngine?
  var touches: [ObjectIdentifier: TrackedTouch] = [:]

  init(engine: BlurtKeyboardEngine) {
    self.engine = engine
  }

  static func slidesToCharacters(_ action: KeyboardAction) -> Bool {
    switch action {
    case .character, .urlDomain, .shift, .page:
      true

    default:
      false
    }
  }

  static func isCharacterTarget(_ action: KeyboardAction) -> Bool {
    switch action {
    case .character, .urlDomain:
      true

    default:
      false
    }
  }

  func handle(_ event: KeyboardGridTouchRecognizer.Event) {
    switch event {
    case let .began(id, point, size):
      layoutSize = size
      handleBegan(id: id, point: point)

    case let .moved(id, point, size):
      layoutSize = size
      handleMoved(id: id, point: point)

    case let .ended(id, point, size):
      layoutSize = size
      handleEnded(id: id, point: point)

    case .cancelled(let id):
      cancelTouch(id)
    }
  }

  func reset() {
    let ids = Array(touches.keys)
    for id in ids {
      cancelTouch(id)
    }
    touchState.reset()
  }

  /// Drops visual highlights for presses that were already typed early when
  /// the keyboard page switched underneath a still-resting finger.
  func clearTypedHighlights() {
    guard let engine else {
      return
    }
    var remaining: Set<KeyboardHitTest.KeySlot> = []
    for tracked in touches.values where !engine.wasTyped(tracked.press) {
      remaining.insert(tracked.slot)
    }
    if touchState.pressedSlots != remaining {
      touchState.pressedSlots = remaining
    }
  }

  func syncVisualSlots() {
    let pressed = Set(touches.values.map(\.slot))
    if touchState.pressedSlots != pressed {
      touchState.pressedSlots = pressed
    }
    let flicked = Set(touches.values.filter(\.flicked).map(\.slot))
    if touchState.flickedSlots != flicked {
      touchState.flickedSlots = flicked
    }
  }

  func cancelTouch(_ id: ObjectIdentifier) {
    guard let tracked = removeTouch(id) else {
      return
    }
    if tracked.isSpacebarDragging {
      engine?.endSpacebarDrag()
    } else {
      engine?.cancel(tracked.press)
    }
  }

  private func handleBegan(id: ObjectIdentifier, point: CGPoint) {
    guard let engine, !engine.state.isSpacebarDragging else {
      return
    }
    let layout = engine.state.layout()
    guard let target = KeyboardHitTest.target(at: point, in: layout, size: layoutSize) else {
      return
    }
    guard isInteractive(target.item.action, engine: engine) else {
      return
    }
    let press = engine.press(target.item.action)
    let tracked = TrackedTouch(
      slot: target.slot,
      target: target,
      press: press,
      startPoint: point,
      lastX: point.x,
      canSlideToCharacters: Self.slidesToCharacters(target.item.action)
    )
    touches[id] = tracked
    syncVisualSlots()
    scheduleLongPress(for: id)
  }

  private func handleMoved(id: ObjectIdentifier, point: CGPoint) {
    guard let engine, var tracked = touches[id] else {
      return
    }
    if tracked.isSpacebarDragging {
      let delta = point.x - tracked.lastX
      tracked.lastX = point.x
      touches[id] = tracked
      engine.updateSpacebarDrag(deltaX: delta)
      return
    }
    if let menu = tracked.menu {
      handleDiacriticMove(id: id, point: point, menu: menu, tracked: &tracked)
      return
    }
    if tracked.target.item.action == .space {
      handleSpaceMove(id: id, point: point, tracked: &tracked)
      return
    }
    if let slop = cancelOnMoveSlop(for: tracked.press.action) {
      if !tracked.target.frame.insetBy(dx: -slop, dy: -slop).contains(point) {
        cancelTouch(id)
      }
      return
    }
    if isPad(engine), let secondary = tracked.target.item.secondary,
      handlePadFlick(id: id, point: point, secondary: secondary, tracked: &tracked, engine: engine)
    {
      return
    }
    if tracked.canSlideToCharacters {
      handleSlideToCharacter(id: id, point: point, tracked: &tracked, engine: engine)
      return
    }
    if !tracked.target.frame.insetBy(dx: -Self.modifierSlop, dy: -Self.modifierSlop).contains(point) {
      tracked.longPressTask?.cancel()
      tracked.longPressTask = nil
      touches[id] = tracked
    }
  }

  private func removeTouch(_ id: ObjectIdentifier) -> TrackedTouch? {
    guard let tracked = touches.removeValue(forKey: id) else {
      return nil
    }
    tracked.longPressTask?.cancel()
    if touchState.activeMenu?.slot == tracked.slot {
      touchState.activeMenu = nil
    }
    syncVisualSlots()
    return tracked
  }

  private func handleEnded(id: ObjectIdentifier, point: CGPoint) {
    guard let engine, let tracked = removeTouch(id) else {
      return
    }
    if tracked.isSpacebarDragging {
      engine.endSpacebarDrag()
      return
    }
    if let menu = tracked.menu {
      if shouldCancelDiacritic(at: point, tracked: tracked) {
        engine.cancel(tracked.press)
        return
      }
      let index = menu.selection(at: point.x - tracked.menuOriginX)
      engine.choose(.init(text: menu.choices[index], isExact: true), for: tracked.press)
      engine.release(tracked.press)
      return
    }
    if case .primary = tracked.press.action {
      if !tracked.target.frame.insetBy(dx: -Self.primarySlop, dy: -Self.primarySlop).contains(point) {
        engine.cancel(tracked.press)
        return
      }
      engine.release(tracked.press)
      return
    }
    if !tracked.canSlideToCharacters, tracked.press.action != .backspace, tracked.target.item.action != .space,
      !tracked.target.frame.insetBy(dx: -Self.modifierSlop, dy: -Self.modifierSlop).contains(point)
    {
      engine.cancel(tracked.press)
      return
    }
    engine.release(tracked.press)
  }

  private func cancelOnMoveSlop(for action: KeyboardAction) -> CGFloat? {
    switch action {
    case .backspace:
      Self.backspaceSlop

    case .primary:
      Self.primarySlop

    default:
      nil
    }
  }

  private func isPad(_ engine: BlurtKeyboardEngine) -> Bool {
    engine.state.device == .pad || engine.state.device == .padPro
  }

  private func isInteractive(_ action: KeyboardAction, engine: BlurtKeyboardEngine) -> Bool {
    if action == .nextKeyboard {
      return false
    }
    if case .primary = action {
      return engine.model.isReturnKeyEnabled
    }
    return true
  }
}
