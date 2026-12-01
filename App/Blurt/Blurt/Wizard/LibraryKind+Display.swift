import BlurtEngine

// Each Library kind as the window draws it — the one table of names and
// glyphs, read by the Library's rows and its filter. The kinds themselves are
// the engine's.
extension LibraryKind {
  var name: String {
    switch self {
    case .recording:
      "Recording"

    case .dictation:
      "Dictation"

    case .file:
      "File"

    case .readAloud:
      KeyActionName.readAloud

    case .ask:
      KeyActionName.ask
    }
  }

  var systemImage: String {
    switch self {
    case .recording:
      "mic"

    case .dictation:
      "text.alignleft"

    case .file:
      "doc"

    case .readAloud:
      "speaker.wave.2"

    case .ask:
      "questionmark.bubble"
    }
  }
}
