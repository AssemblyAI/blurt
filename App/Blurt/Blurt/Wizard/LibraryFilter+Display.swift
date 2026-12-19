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
      "No Library Items"

    case .recordings:
      "No Recordings"

    case .dictations:
      "No Dictations"

    case .files:
      "No Files"

    case .spoken:
      "No Readings or Answers"
    }
  }

  var emptyHint: String {
    switch self {
    case .all:
      ""

    case .recordings:
      "Click Record to transcribe a meeting or voice memo."

    case .dictations:
      "Click in a text field, then press your dictation key."

    case .files:
      "Drop an audio or video file here to transcribe it."

    case .spoken:
      "Select text, then use Read Selection Aloud or Ask About Selection."
    }
  }
}
