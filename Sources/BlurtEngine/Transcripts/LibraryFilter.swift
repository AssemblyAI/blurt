import Foundation

/// The Library's filter: everything, or one family of entry — and, with the
/// search, which entries the list shows. Titles, glyphs and empty-list copy
/// are the host's (the Mac app's `LibraryFilter+Display.swift`).
public enum LibraryFilter: Sendable, Hashable, CaseIterable {
  case all, recordings, dictations, files, spoken

  /// Whether this filter shows `entry`. Spoken holds answers as well as
  /// readings: both are read-alouds in the store.
  public func includes(_ entry: SavedTranscript) -> Bool {
    switch self {
    case .all:
      true

    case .recordings:
      entry.kind == .recording

    case .dictations:
      entry.kind == .dictation

    case .files:
      entry.kind == .file

    case .spoken:
      entry.kind == .readAloud
    }
  }

  /// `history`, filtered: by kind, then — unless `query` is blank — by a case-
  /// and diacritic-blind match against the title, the transcript, an answer's
  /// request, and every fetched task result, field by field, stopping at the
  /// first match. Order kept.
  public func entries(in history: [SavedTranscript], matching query: String?) -> [SavedTranscript] {
    let needle = query?.trimmedNonEmpty()
    return history.filter { entry in
      guard includes(entry) else {
        return false
      }
      guard let needle else {
        return true
      }
      return entry.title.localizedStandardContains(needle) || entry.text.localizedStandardContains(needle)
        || entry.request?.localizedStandardContains(needle) == true
        || entry.results.values.contains { $0.localizedStandardContains(needle) }
    }
  }
}
