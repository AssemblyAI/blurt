import Foundation

/// The Library's filter: everything, or one family of entry — and, with the
/// search, which entries the list shows. Titles, glyphs and empty-list copy
/// are the host's (the Mac app's `LibraryFilter+Display.swift`).
public enum LibraryFilter: Sendable, Hashable, CaseIterable {
  case all, recordings, dictations, files, spoken

  /// Filtering and previewing a match must agree even when the keyboard
  /// and the transcript use different apostrophes.
  public struct Query: Sendable {
    private let needle: String
    private let hasApostrophe: Bool

    public init?(_ query: String?) {
      guard let trimmed = query?.trimmedNonEmpty() else {
        return nil
      }
      needle = trimmed.replacingOccurrences(of: "’", with: "'")
      hasApostrophe = needle.contains("'")
    }

    public func range(in text: String) -> Range<String.Index>? {
      guard hasApostrophe else {
        return text.localizedStandardRange(of: needle)
      }
      let folded = text.replacingOccurrences(of: "’", with: "'")
      guard let match = folded.localizedStandardRange(of: needle) else {
        return nil
      }
      // Both apostrophes occupy one UTF-16 unit but different UTF-8 lengths.
      return Range(NSRange(match, in: folded), in: text)
    }
  }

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
    let search = Query(query)
    return history.filter { entry in
      guard includes(entry) else {
        return false
      }
      guard let search else {
        return true
      }
      return search.range(in: entry.title) != nil || search.range(in: entry.text) != nil
        || entry.request.flatMap(search.range) != nil
        || entry.results.values.contains { search.range(in: $0) != nil }
    }
  }
}
