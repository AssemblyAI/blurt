import Accessibility
import AppKit
import BlurtEngine
import SwiftUI

extension SavedTranscript {
  var deletionTitle: String {
    switch LibraryKind(self) {
    case .recording:
      "Delete this recording?"

    case .dictation:
      "Delete this dictation?"

    case .file:
      "Delete this transcript?"

    case .readAloud:
      "Delete this reading?"

    case .ask:
      "Delete this answer?"
    }
  }

  var deletionMessage: String {
    switch kind {
    case .recording:
      needsTranscription
        ? "This deletes the recording. You can’t undo this."
        : "This deletes the recording and its transcript. You can’t undo this."

    case .file:
      "The original file won’t be deleted. You can’t undo this."

    case .readAloud:
      "This deletes the text and its saved audio. You can’t undo this."

    case .dictation:
      "You can’t undo this."
    }
  }
}

extension View {
  /// The one delete confirmation for a saved entry, wherever it's deleted
  /// from — the Recent list's row, its menu, the Delete key, the sheet: a
  /// destructive Delete, and a message saying what goes with it.
  /// `willDelete` hears the entry just before it goes — the list moves its
  /// selection on. `closesSheet` is for the transcript sheet's own Delete,
  /// where deleting the open entry closes the sheet the dialog belongs to:
  /// there the delete waits for the dialog to finish closing, or the sheet
  /// is torn down mid-animation and left empty. Everywhere else it's immediate.
  func deleteConfirmation(
    for entry: Binding<SavedTranscript?>,
    model: TranscriptsModel,
    closesSheet: Bool = false,
    willDelete: @escaping (SavedTranscript) -> Void = { _ in
      // Most callers have nothing to do before the entry goes.
    }
  ) -> some View {
    // A title that doesn't depend on the entry: it would read "Delete “”?"
    // for the moment the dialog animates out after the entry is cleared.
    confirmationDialog(
      entry.wrappedValue?.deletionTitle ?? "Delete this item?",
      isPresented: entry.isPresent(),
      presenting: entry.wrappedValue
    ) { entry in
      Button("Delete", role: .destructive) {
        willDelete(entry)
        if closesSheet {
          Task {
            try? await Task.sleep(for: .milliseconds(350))
            model.delete(entry)
          }
        } else {
          model.delete(entry)
        }
      }
      // Explicit, so Return lands on Cancel and never on the destructive button.
      Button("Cancel", role: .cancel) {
        // Dismissing is the whole action: the system closes the dialog.
      }
    } message: { entry in
      // No title: the item is the one just chosen, and a long title made the
      // dialog about the words rather than the choice.
      Text(entry.deletionMessage)
    }
  }
}

extension NSPasteboard {
  /// Copies `text` for the history's Copy actions — the list's and the
  /// sheet's — and says so to VoiceOver, since the write has no visible effect.
  static func copyAnnounced(_ text: String) {
    ClipboardCopy.copy(text)
    AccessibilityNotification.Announcement("Copied").post()
  }
}
