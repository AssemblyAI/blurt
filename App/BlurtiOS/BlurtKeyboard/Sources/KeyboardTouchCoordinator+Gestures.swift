import BlurtDesign
import BlurtiOSCore
import CoreFoundation
import CoreGraphics

extension KeyboardTouchCoordinator {
  private static let diacriticCancelBelow: CGFloat = 60
  private static let diacriticCancelAbove: CGFloat = 120

  func shouldCancelDiacritic(at point: CGPoint, tracked: TrackedTouch) -> Bool {
    point.y > tracked.target.frame.maxY + Self.diacriticCancelBelow
      || point.y > layoutSize.height + Self.slideEdgeMargin
      || point.y < tracked.target.frame.minY - Self.diacriticCancelAbove
  }

  func handleDiacriticMove(
    id: ObjectIdentifier, point: CGPoint, menu: KeyboardDiacritics.Menu, tracked: inout TrackedTouch
  ) {
    if shouldCancelDiacritic(at: point, tracked: tracked) {
      cancelTouch(id)
      return
    }
    let index = menu.selection(at: point.x - tracked.menuOriginX)
    if index != tracked.selectedDiacriticIndex {
      tracked.selectedDiacriticIndex = index
      touches[id] = tracked
      selectDiacritic(index, in: menu, slot: tracked.slot, press: tracked.press, notifyHaptic: true)
    }
  }

  func handleSpaceMove(id: ObjectIdentifier, point: CGPoint, tracked: inout TrackedTouch) {
    tracked.lastX = point.x
    let dx = point.x - tracked.startPoint.x
    let dy = point.y - tracked.startPoint.y
    if hypot(dx, dy) > Self.spaceMoveCancelThreshold {
      tracked.longPressTask?.cancel()
      tracked.longPressTask = nil
    }
    touches[id] = tracked
    let cancelX = max(tracked.target.frame.width * 1.2, 80)
    if abs(dx) > cancelX || abs(dy) > 80 {
      cancelTouch(id)
    }
  }

  func handlePadFlick(
    id: ObjectIdentifier,
    point: CGPoint,
    secondary: String,
    tracked: inout TrackedTouch,
    engine: BlurtKeyboardEngine
  ) -> Bool {
    let dy = point.y - tracked.startPoint.y
    let dx = point.x - tracked.startPoint.x
    guard tracked.flicked || (dy > Self.flickThreshold && dy > abs(dx)) else {
      return false
    }
    let nowFlicked = dy > Self.flickThreshold
    tracked.flicked = nowFlicked
    if nowFlicked {
      tracked.longPressTask?.cancel()
      tracked.longPressTask = nil
    }
    touches[id] = tracked
    engine.choose(nowFlicked ? .init(text: secondary, isExact: false) : nil, for: tracked.press)
    syncVisualSlots()
    return true
  }

  func handleSlideToCharacter(
    id: ObjectIdentifier,
    point: CGPoint,
    tracked: inout TrackedTouch,
    engine: BlurtKeyboardEngine
  ) {
    let layout = engine.state.layout()
    guard
      let newTarget = KeyboardHitTest.target(
        at: point, in: layout, size: layoutSize, edgeMargin: Self.slideEdgeMargin
      )
    else {
      cancelTouch(id)
      return
    }
    guard newTarget.slot != tracked.slot, Self.isCharacterTarget(newTarget.item.action) else {
      return
    }
    // A press already typed early by another thumb cannot retarget to a second key.
    guard engine.canHold(tracked.press) || engine.canRetargetModifier(tracked.press) else {
      return
    }
    tracked.longPressTask?.cancel()
    tracked.longPressTask = nil
    tracked.press = engine.retarget(tracked.press, to: newTarget.item.action)
    tracked.slot = newTarget.slot
    tracked.target = newTarget
    tracked.startPoint = point
    tracked.lastX = point.x
    touches[id] = tracked
    syncVisualSlots()
    scheduleLongPress(for: id)
  }

  func scheduleLongPress(for id: ObjectIdentifier) {
    guard let engine, var tracked = touches[id] else {
      return
    }
    tracked.longPressTask?.cancel()
    tracked.longPressTask = nil
    if tracked.target.item.action == .space {
      tracked.longPressTask = makeSpaceHoldTask(for: id, press: tracked.press)
      touches[id] = tracked
      return
    }
    let choices = KeyboardDiacritics.alternatives(
      for: tracked.target.item.action,
      uppercased: engine.state.keyboardCase.isUppercased,
      field: engine.state.fieldType,
      page: engine.state.page
    )
    if !choices.isEmpty {
      tracked.longPressTask = makeDiacriticTask(for: id, tracked: tracked, choices: choices)
    }
    touches[id] = tracked
  }

  func selectDiacritic(
    _ index: Int,
    in menu: KeyboardDiacritics.Menu,
    slot: KeyboardHitTest.KeySlot,
    press: KeyPressOrder.Press,
    notifyHaptic: Bool
  ) {
    touchState.activeMenu = KeyboardTouchState.ActiveMenu(slot: slot, menu: menu, selectedIndex: index)
    engine?.choose(.init(text: menu.choices[index], isExact: true), for: press)
    if notifyHaptic {
      engine?.feedback.select()
    }
  }

  private func makeSpaceHoldTask(for id: ObjectIdentifier, press: KeyPressOrder.Press) -> Task<Void, Never> {
    Task { [weak self] in
      try? await Task.sleep(for: .seconds(DesignTokens.Motion.spaceHold))
      guard !Task.isCancelled, let self, let engine,
        var live = touches[id], live.press == press, engine.canHold(press)
      else {
        return
      }
      live.isSpacebarDragging = true
      touches[id] = live
      engine.beginSpacebarDrag()
    }
  }

  private func makeDiacriticTask(
    for id: ObjectIdentifier,
    tracked: TrackedTouch,
    choices: [String]
  ) -> Task<Void, Never> {
    let inset = DesignTokens.Metrics.styleChipGap
    let center = tracked.target.centerX - inset
    let availableWidth = tracked.target.rowWidth - inset * 2
    let press = tracked.press
    return Task { [weak self] in
      try? await Task.sleep(for: .milliseconds(380))
      guard !Task.isCancelled, let self, let engine,
        var live = touches[id], live.press == press, !live.flicked, engine.canHold(press),
        let opened = KeyboardDiacritics.Menu(choices: choices, center: center, availableWidth: availableWidth)
      else {
        return
      }
      live.menu = opened
      live.menuOriginX = live.lastX
      let initialIndex = opened.selection(at: 0)
      live.selectedDiacriticIndex = initialIndex
      touches[id] = live
      selectDiacritic(initialIndex, in: opened, slot: live.slot, press: press, notifyHaptic: true)
    }
  }
}
