import BlurtEngine

// How the transcript sheet's "View:" pop-up shows each facet: its title, its
// symbol, and what the text area says while it's on its way. The facets
// themselves, and the transforms behind them, are the engine's.
extension TranscriptFacet {
  var title: String {
    switch self {
    case .full:
      "Full Transcript"

    case .plain:
      "Plain Text"

    case .meetingNotes:
      "Meeting Notes"

    case .summary:
      "Summary"

    case .keyPoints:
      "Key Points"

    case .actionItems:
      "To-Do List"

    case .namedEntities:
      "Names and Numbers"

    case .speakerSummary:
      "Speaker Summary"

    case .speakerQuotes:
      "Speaker Quotes"

    case .custom:
      "Custom Result"
    }
  }

  var failureTitle: String {
    switch self {
    case .full, .plain:
      "Couldn’t transcribe this audio."

    case .custom:
      "Couldn’t complete your request."

    default:
      "Couldn’t create the \(title.lowercased())."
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
      "Processing your request…"

    default:
      "Creating \(title.lowercased())…"
    }
  }
}
