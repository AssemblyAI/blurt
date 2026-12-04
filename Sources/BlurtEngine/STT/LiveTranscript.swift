/// A recording's transcript as it streams in: the turns the realtime API has
/// settled, and the one still being spoken. A value type — the app folds each
/// `LiveTurn` in and renders the result — so the bookkeeping is testable
/// without a socket.
///
/// Append-only: turns arrive in order, so a final either replaces the last
/// settled turn (a re-send) or follows it, and only the one being spoken is
/// held apart. Nothing is re-sorted or rebuilt per update, however long the
/// meeting: a final is folded into `speakerTurns` where it lands.
public struct LiveTranscript: Equatable, Sendable {
  /// How the last settled turn went into `speakerTurns`, so a re-send of it
  /// can be taken back out before its replacement goes in.
  private enum Fold: Equatable, Sendable {
    /// It said nothing, so it added nothing.
    case skipped
    /// It became a turn of its own.
    case appended
    /// It was joined onto the turn before it, whose text was this many UTF-8
    /// bytes long until then.
    case merged(keeping: Int)
  }

  /// The settled turns, in order.
  public private(set) var finals: [LiveTurn] = []

  /// The settled turns as the view draws them. With more than one speaker,
  /// one turn per change of speaker; with one, a paragraph per turn and no
  /// label — the same shapes `text` writes. Updated only when a final lands,
  /// not on each partial, and then only at its end, so the view redrawing
  /// what's being said doesn't rewalk the whole meeting.
  public private(set) var speakerTurns: [SpeakerTurn] = []

  /// The turn being spoken now.
  private var current: LiveTurn?

  /// How many settled turns that said something each speaker label has — the
  /// labels `SpeakerTurn.isMultiSpeaker` counts, kept as the turns land.
  private var speakerCounts: [String: Int] = [:]

  /// Whether `speakerTurns` is in its labelled, more-than-one-speaker shape.
  /// The whole list is rebuilt only when this flips.
  private var isMultiSpeaker = false  // mutate-ok: set at the first final; `text` of no turns is ""

  /// How the last of `finals` was folded in.
  private var lastFold = Fold.skipped

  /// What is being said right now, if anything.
  public var partial: String? { current?.transcript.trimmedNonEmpty() }

  /// The settled text as it is saved: `Speaker A: …` paragraphs with more
  /// than one speaker — the async transcripts' shape, so the transforms read
  /// both the same way — else the plain text.
  public var text: String {
    // `speakerTurns` labels its turns only when more than one speaker spoke.
    isMultiSpeaker ? SpeakerTurn.labelled(speakerTurns) : plainText
  }

  /// The settled text without speaker labels: one paragraph per turn. An
  /// empty final's speaker label counts for nothing, here and in `text`, so
  /// the two never disagree.
  public var plainText: String {
    finals.filter { Self.isSpoken($0) }.map(\.transcript).joined(separator: "\n\n")
  }

  public init() {
    // Nothing to set up: a fresh transcript has heard no turns.
  }

  /// Whether `turn` said something — the only turns `speakerTurns` and `text`
  /// show.
  private static func isSpoken(_ turn: LiveTurn) -> Bool {
    turn.transcript.trimmedNonEmpty() != nil
  }

  /// Folds in one update from the live session.
  public mutating func apply(_ turn: LiveTurn) {
    guard turn.isFinal else {
      current = turn
      return
    }
    if current?.order == turn.order { current = nil }
    if let last = finals.last, last.order == turn.order {
      finals[finals.count - 1] = turn
      unfoldLast()
      count(last, by: -1)
    } else {
      finals.append(turn)
    }
    count(turn, by: 1)
    let multi = speakerCounts.count > 1
    if multi == isMultiSpeaker {
      fold(turn)
    } else {
      isMultiSpeaker = multi
      speakerTurns = []
      for settled in finals {
        fold(settled)
      }
    }
  }

  /// Adds `turn`'s label to `speakerCounts` (`delta` 1) or takes it back out
  /// (-1), dropping a label no spoken turn has any more.
  private mutating func count(_ turn: LiveTurn, by delta: Int) {
    guard Self.isSpoken(turn), let speaker = turn.speaker else {
      return
    }
    let total = speakerCounts[speaker, default: 0] + delta
    speakerCounts[speaker] = total > 0 ? total : nil
  }

  /// Puts `turn` at the end of `speakerTurns`: its own paragraph with one
  /// speaker, else joined onto the last turn when the same speaker is still
  /// talking. Appends in place, so a long run by one speaker isn't copied
  /// once per turn.
  private mutating func fold(_ turn: LiveTurn) {
    guard Self.isSpoken(turn) else {
      lastFold = .skipped
      return
    }
    guard isMultiSpeaker else {
      speakerTurns.append(SpeakerTurn(speaker: nil, text: turn.transcript))
      lastFold = .appended
      return
    }
    // The speaker alone is compared, not the last turn copied out: a copy
    // would share its text, and the append below would then copy it whole.
    guard speakerTurns.last.map({ $0.speaker == turn.speaker }) == true else {
      speakerTurns.append(SpeakerTurn(speaker: turn.speaker, text: turn.transcript))
      lastFold = .appended
      return
    }
    var joined = speakerTurns.removeLast().text
    lastFold = .merged(keeping: joined.utf8.count)
    joined += " " + turn.transcript
    speakerTurns.append(SpeakerTurn(speaker: turn.speaker, text: joined))
  }

  /// Takes the last final back out of `speakerTurns`, as `fold` put it in.
  private mutating func unfoldLast() {
    switch lastFold {
    case .skipped:
      break

    case .appended:
      speakerTurns.removeLast()

    case .merged(let keeping):
      let merged = speakerTurns.removeLast()
      // The cut is where the earlier text ended, before the joining space, so
      // it falls on a character boundary.
      let cut = merged.text.utf8.index(merged.text.startIndex, offsetBy: keeping)
      speakerTurns.append(SpeakerTurn(speaker: merged.speaker, text: String(merged.text[..<cut])))
    }
    lastFold = .skipped
  }
}
