import BlurtEngine

// How the transcript sheet's "View:" pop-up shows each facet: its title, its
// symbol, and what the text area says while it's on its way. The facets
// themselves, and the transforms behind them, are the engine's.
extension TranscriptFacet {
  var title: String {
    switch self {
    case .full:
      "Full"

    case .plain:
      "Plain text"

    case .meetingNotes:
      "Meeting notes"

    case .summary:
      "Summary"

    case .keyPoints:
      "Key points"

    case .actionItems:
      "To-do list"

    case .namedEntities:
      "Named entities"

    case .speakerSummary:
      "Speaker summary"

    case .speakerQuotes:
      "Speaker quotes"

    case .custom:
      "Custom"
    }
  }

  var systemImage: String {
    switch self {
    case .full:
      "text.alignleft"

    case .plain:
      "text.justify.leading"

    case .meetingNotes:
      "note.text"

    case .summary:
      "doc.text"

    case .keyPoints:
      "list.bullet"

    case .actionItems:
      "checklist"

    case .namedEntities:
      "person.text.rectangle"

    case .speakerSummary:
      "person.2"

    case .speakerQuotes:
      "quote.bubble"

    case .custom:
      "cube"
    }
  }

  /// What the text area says while this facet is on its way.
  var progressTitle: String {
    switch self {
    case .full, .plain:
      "Transcribing…"

    case .custom:
      "Working on it…"

    default:
      "Writing \(title.lowercased())…"
    }
  }
}
