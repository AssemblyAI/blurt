import BlurtEngine

// The Library filter as the window shows it: its title and glyph in the Filter
// menu, and what an empty list says under it. Which entries each one shows is
// the engine's.
extension LibraryFilter {
  var title: String {
    switch self {
    case .all:
      "All"

    case .recordings:
      "Recordings"

    case .dictations:
      "Dictations"

    case .files:
      "Files"

    case .spoken:
      LibraryKind.readAloud.name
    }
  }

  var systemImage: String {
    switch self {
    case .all:
      "tray"

    case .recordings:
      LibraryKind.recording.systemImage

    case .dictations:
      LibraryKind.dictation.systemImage

    case .files:
      LibraryKind.file.systemImage

    case .spoken:
      LibraryKind.readAloud.systemImage
    }
  }

  var emptyTitle: String {
    switch self {
    case .all:
      "Nothing yet"

    case .recordings:
      "No recordings yet"

    case .dictations:
      "No dictations yet"

    case .files:
      "No files yet"

    case .spoken:
      "Nothing spoken yet"
    }
  }

  var emptyHint: String {
    switch self {
    case .all:
      ""

    case .recordings:
      "Press Record to capture a meeting or a voice memo."

    case .dictations:
      "Click a text field and press your dictation key."

    case .files:
      "Drop an audio or video file on this window."

    case .spoken:
      "Select text and press your read-aloud or ask key."
    }
  }
}
