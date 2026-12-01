import Foundation

// MARK: - The style picker in the bar

extension KeyboardModel {
  /// The active style's chip at the bar's leading end: ready and idle, with
  /// at least one style beside Default to pick, and nothing else to say. A
  /// status line takes the place, as it would on an empty bar.
  package var showsStyleChip: Bool {
    styleMenu?.hasChoices == true && termDraft == nil && statusLine == nil && isSettled && handshake.isIdle
  }

  /// The bar is the row of style chips: opened from the chip, and only while
  /// the chip could show.
  package var showsStylePicker: Bool { stylePickerOpen && showsStyleChip }

  /// Reads the app's styles (`StyleSync.publish`), with this keyboard's pick
  /// on top while the app has not applied it yet. At every appearance and
  /// every time the app republishes.
  package func readStyleMenu() {
    guard hasFullAccess, let menu = store.styleMenu else {
      styleMenu = nil
      stylePickerOpen = false
      return
    }
    styleMenu = store.styleChoice.map { menu.choosing($0.id) } ?? menu
    if !menu.hasChoices { stylePickerOpen = false }
  }

  /// The row closes for good once something else takes the bar — a status
  /// line, a dictation from another keyboard — rather than coming back by
  /// itself when the bar settles. After every phase and readiness change.
  package func closeHiddenStylePicker() {
    if !showsStyleChip { stylePickerOpen = false }
  }

  /// The chip was tapped: the row of styles opens, or closes again.
  package func toggleStylePicker() {
    stylePickerOpen = !stylePickerOpen && showsStyleChip
  }

  /// A style in the row was tapped: it is the active one from the next
  /// dictation on, sticky, as a tap on the app's own chips is. The pick goes
  /// to the app over the App Group (`StyleSync.applyChoice`), and the chip
  /// names it at once. Picking the style already active only closes the row.
  package func chooseStyle(_ id: String) {
    stylePickerOpen = false
    guard let menu = styleMenu, menu.items.contains(where: { $0.id == id }) else {
      return
    }
    guard id != menu.activeID else {
      return
    }
    store.styleChoice = StyleChoice(id: id)
    store.post(BlurtShared.Signal.styleChoice)
    styleMenu = menu.choosing(id)
  }
}
