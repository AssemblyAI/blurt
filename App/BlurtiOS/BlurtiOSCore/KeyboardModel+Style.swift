// MARK: - Writing Style in the keyboard menu

extension KeyboardModel {
  /// An expired session does not prevent choosing the next dictation’s style.
  package var canChooseStyle: Bool {
    hasFullAccess && styleMenu?.hasChoices == true && termDraft == nil && isSettled
      && (handshake.isIdle || handshake.unreadyReason != nil)
  }

  package var showsStylePicker: Bool { stylePickerOpen && canChooseStyle }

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

  /// Dismiss when a dictation starts or access changes.
  package func closeHiddenStylePicker() {
    if !canChooseStyle { stylePickerOpen = false }
  }

  package func toggleStylePicker() {
    stylePickerOpen = !stylePickerOpen && canChooseStyle
  }

  /// Publish the choice now so the next press uses it.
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
