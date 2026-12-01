/// The transcript sheet's views, in its "View:" pop-up: the transcript itself,
/// the stock transforms, and the user's own request. Titles and symbols are the
/// app's (`TranscriptFacet+Display.swift` there); the instructions behind them
/// are `TranscriptTransform`'s. Raw values key the saved results, so they never
/// change once shipped.
public enum TranscriptFacet: String, Hashable, CaseIterable, Sendable {
  case full, plain, meetingNotes, summary, keyPoints, actionItems, namedEntities, speakerSummary, speakerQuotes, custom

  /// The engine transform behind this view; nil for Full, and for Custom
  /// until there is a request.
  public func transform(custom: String) -> TranscriptTransform? {
    switch self {
    case .full, .plain:
      nil

    case .meetingNotes:
      .meetingNotes

    case .summary:
      .summary

    case .keyPoints:
      .keyPoints

    case .actionItems:
      .actionItems

    case .namedEntities:
      .namedEntities

    case .speakerSummary:
      .speakerSummary

    case .speakerQuotes:
      .speakerQuotes

    case .custom:
      custom.isEmpty ? nil : .custom(custom)
    }
  }
}
