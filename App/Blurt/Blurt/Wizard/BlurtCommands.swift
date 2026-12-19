import SwiftUI

/// App-menu commands. The standard ⌘, "Settings…" item is supplied by the
/// `Settings` scene itself (see `BlurtApp`).
struct BlurtCommands: Commands {
  var appDelegate: AppDelegate
  @FocusedValue(\.focusHistorySearch)
  private var focusHistorySearch
  @FocusedValue(\.importAudioFile)
  private var importAudioFile
  @FocusedValue(\.renameRecording)
  private var renameRecording

  var body: some Commands {
    // "Check for Updates…" sits just below "About Blurt" in the app menu — the
    // conventional macOS spot, and the placement Sparkle's own SwiftUI guidance
    // uses (`CommandGroup(after: .appInfo)`). It drives the same Sparkle updater
    // as the Settings button (see `UpdaterModel`), and is disabled while a check
    // is already running or in builds that don't update. The ellipsis marks that
    // it opens Sparkle's window, where an update still needs the user's go-ahead.
    CommandGroup(after: .appInfo) {
      CheckForUpdatesButton(model: appDelegate.updaterModel)
    }
    // Blurt ships no help book, so SwiftUI's default "Blurt Help" item would
    // open nothing; it's replaced with the two outbound links that do belong
    // here — the issue tracker (also in the main window's footer) and the
    // share intent, which moved out of that footer so its quietest line stops
    // reading as an ad. No ellipses: they open a page and ask nothing more, the
    // way Apple's own Help-menu links read. Each omits itself if its URL fails
    // to build.
    // File › Open… (⌘O): the main window's file panel, to transcribe an audio
    // or video file — the menu's way to what the toolbar's Browse does. In
    // place of New, which a single-window app has nothing to offer.
    CommandGroup(replacing: .newItem) {
      Button("Open…") { importAudioFile?.wrappedValue = true }
        .keyboardShortcut("o")
        .disabled(importAudioFile == nil)
      Button("Rename") { renameRecording?() }
        .disabled(renameRecording == nil)
    }
    // Edit › Find (⌘F): focuses the Recent list's search field, as any Mac
    // window with a search field answers to.
    CommandGroup(after: .textEditing) {
      Button("Find") { focusHistorySearch?.wrappedValue = .search }
        .keyboardShortcut("f")
        .disabled(focusHistorySearch == nil)
    }
    CommandGroup(replacing: .help) {
      if let url = BlurtLinks.reportBug {
        Link("Report a Bug", destination: url)
      }
      if let url = BlurtLinks.shareOnLinkedIn {
        if BlurtLinks.reportBug != nil { Divider() }
        Link("Share Blurt on LinkedIn", destination: url)
      }
    }
  }
}
