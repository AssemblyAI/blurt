/// Each Library row's details by entry id, kept while what they were worked
/// out from is unchanged: a word count walks the whole transcript, and a long
/// recording runs to tens of thousands of words, so the list redraws without
/// recounting them. Updated when the history changes, never per search
/// keystroke. (A string compared with itself is a pointer check.)
public struct LibraryDetails: Sendable {
  /// One row's details and every input they read.
  private struct Cached: Sendable {
    let source: String
    let style: String?
    let needsTranscription: Bool
    let isCutShort: Bool
    let text: String
  }

  private var byID: [SavedTranscript.ID: Cached] = [:]

  public init() {
    // Empty until the first `update(from:kindName:)`.
  }

  /// Brings the details up to date with `history`: kept for an entry whose
  /// transcript, style and transcription state are unchanged, worked out
  /// afresh otherwise, and dropped for an entry no longer there. Ids are
  /// unique in a healthy history; a duplicate keeps the first rather than
  /// trapping.
  public mutating func update(from history: [SavedTranscript], kindName: (LibraryKind) -> String) {
    let previous = byID
    byID = Dictionary(
      history.map { entry in
        let source = entry.plainText ?? entry.text
        if let cached = previous[entry.id], cached.source == source, cached.style == entry.style,
          cached.needsTranscription == entry.needsTranscription, cached.isCutShort == entry.isCutShort
        {
          return (entry.id, cached)
        }
        let text = LibraryDay.details(of: entry, kindName: kindName)
        let fresh = Cached(
          source: source,
          style: entry.style,
          needsTranscription: entry.needsTranscription,
          isCutShort: entry.isCutShort,
          text: text
        )
        return (entry.id, fresh)
      }
    ) { first, _ in first }
  }

  /// The details worked out for the entry `id`, if they have been.
  public subscript(id: SavedTranscript.ID) -> String? {
    byID[id]?.text
  }
}
