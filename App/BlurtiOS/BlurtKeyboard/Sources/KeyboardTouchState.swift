import BlurtiOSCore
import Observation

/// Live visual touch state for keys rendered by `BlurtKeyRows`.
@MainActor
@Observable
final class KeyboardTouchState {
  struct ActiveMenu {
    let slot: KeyboardHitTest.KeySlot
    let menu: KeyboardDiacritics.Menu
    let selectedIndex: Int
  }

  var pressedSlots: Set<KeyboardHitTest.KeySlot> = []
  var activeMenu: ActiveMenu?
  var flickedSlots: Set<KeyboardHitTest.KeySlot> = []

  func reset() {
    if !pressedSlots.isEmpty { pressedSlots = [] }
    if activeMenu != nil { activeMenu = nil }
    if !flickedSlots.isEmpty { flickedSlots = [] }
  }
}
