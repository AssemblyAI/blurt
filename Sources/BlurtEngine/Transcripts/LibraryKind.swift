/// What a Library entry is, as the window lists it. An answer is its own kind
/// here, though the store files it as a read-aloud with a request. Each kind's
/// name and glyph are the host's (the Mac app's `LibraryKind+Display.swift`).
public enum LibraryKind: Sendable, Hashable, CaseIterable {
  case recording, dictation, file, readAloud, ask

  /// The kind `entry` is listed as.
  public init(_ entry: SavedTranscript) {
    switch entry.kind {
    case .recording:
      self = .recording

    case .dictation:
      self = .dictation

    case .file:
      self = .file

    case .readAloud:
      self = entry.request == nil ? .readAloud : .ask
    }
  }
}
