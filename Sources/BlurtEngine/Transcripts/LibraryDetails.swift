/// Each Library row's details by entry id, kept while what they were worked
/// out from is unchanged: a word count walks the whole transcript, and a long
/// recording runs to tens of thousands of words, so the list redraws without
/// recounting them. Updated when the history changes, never per search
/// keystroke. (A string compared with itself is a pointer check.)
public struct LibraryDetails: Sendable {
  /// Everything a row's details are worked out from.
  private struct Inputs: Equatable, Sendable {
    let source: String
    let style: String?
    let needsTranscription: Bool
    let isCutShort: Bool

    init(_ entry: SavedTranscript) {
      source = entry.plainText ?? entry.text
      style = entry.style
      needsTranscription = entry.needsTranscription
      isCutShort = entry.isCutShort
    }
  }

  private struct Cached: Sendable {
    let inputs: Inputs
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
        let inputs = Inputs(entry)
        if let cached = previous[entry.id], cached.inputs == inputs {
          return (entry.id, cached)
        }
        return (entry.id, Cached(inputs: inputs, text: LibraryDay.details(of: entry, kindName: kindName)))
      }
    ) { first, _ in first }
  }

  /// The details worked out for the entry `id`, if they have been.
  public subscript(id: SavedTranscript.ID) -> String? {
    byID[id]?.text
  }
}
