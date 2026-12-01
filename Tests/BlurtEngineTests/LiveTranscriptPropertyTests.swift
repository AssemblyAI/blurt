import Testing

@testable import BlurtEngine

/// `LiveTranscript` over generated sessions: turns growing through partials to
/// a final, finals re-sent with a correction (before or after the next turn's
/// first partial), empty finals, one speaker or several. Whatever the order, no
/// settled text is lost or duplicated across turns. Seeded, so a failure replays
/// exactly.
@Suite("LiveTranscript properties")
struct LiveTranscriptPropertyTests {
  /// A session as the realtime API sends it, and what each turn finally said.
  struct Session {
    var updates: [LiveTurn] = []
    /// The last final of each order, in order.
    var settled: [(order: Int, turn: LiveTurn)] = []
  }

  static let words = ["so", "the", "plan", "is", "ship", "it", "Friday", "okay", "yes", "no", "café", "😀"]
  static let speakers: [String?] = ["A", "B", "C", nil]

  static func utterance(_ rng: inout Seeded) -> String {
    switch Int.random(in: 0..<10, using: &rng) {
    case 0:
      return ["", " ", "\n"].randomElement(using: &rng) ?? ""

    default:
      let count = Int.random(in: 1...8, using: &rng)
      return (0..<count).map { _ in words.randomElement(using: &rng) ?? "so" }.joined(separator: " ")
    }
  }

  static func session(_ rng: inout Seeded) -> Session {
    var session = Session()
    let cast = Array(speakers.shuffled(using: &rng).prefix(Int.random(in: 1...3, using: &rng)))
    for order in 0..<Int.random(in: 0...12, using: &rng) {
      let speaker = cast[Int.random(in: 0..<cast.count, using: &rng)]
      let said = utterance(&rng)
      let parts = said.split(separator: " ")
      // Partials grow word by word; some turns go straight to their final.
      for count in stride(from: 1, to: parts.count, by: Int.random(in: 1...3, using: &rng)) {
        let partial = parts.prefix(count).joined(separator: " ")
        session.updates.append(LiveTurn(order: order, transcript: partial, isFinal: false, speaker: speaker))
      }
      var final = LiveTurn(order: order, transcript: said, isFinal: true, speaker: speaker)
      session.updates.append(final)
      if Int.random(in: 0..<5, using: &rng) == 0 {
        // A re-send, sometimes after the next turn's first partial is in.
        if Bool.random(using: &rng) {
          session.updates.append(LiveTurn(order: order + 1, transcript: "so", isFinal: false, speaker: speaker))
        }
        final = LiveTurn(order: order, transcript: utterance(&rng), isFinal: true, speaker: speaker)
        session.updates.append(final)
      }
      session.settled.append((order, final))
    }
    return session
  }

  static func spoken(_ settled: [(order: Int, turn: LiveTurn)]) -> [LiveTurn] {
    settled.map(\.turn).filter { $0.transcript.trimmedNonEmpty() != nil }
  }

  static func words(_ text: String) -> [Substring] { text.split(whereSeparator: \.isWhitespace) }

  @Test("each turn's last final is kept once, in order, and nothing else settles")
  func noTextLostOrDuplicated() {
    var rng = Seeded(name: "LiveTranscript.turns")
    for _ in 0..<3_000 {
      let session = Self.session(&rng)
      var transcript = LiveTranscript()
      for update in session.updates {
        transcript.apply(update)
        let orders = transcript.finals.map(\.order)
        #expect(zip(orders, orders.dropFirst()).allSatisfy { $0 < $1 }, "orders \(orders) after \(update)")
        if update.isFinal {
          #expect(transcript.finals.last == update)
        } else {
          #expect(transcript.partial == update.transcript.trimmedNonEmpty())
        }
      }
      let context = "\(session.updates)"
      #expect(transcript.finals == session.settled.map(\.turn), "\(context)")
      let spoken = Self.spoken(session.settled)
      #expect(transcript.plainText == spoken.map(\.transcript).joined(separator: "\n\n"), "\(context)")
      // Labelled or not, the saved text says the same words in the same order.
      let labelled = transcript.speakerTurns.contains { $0.speaker != nil }
      let labels = labelled ? transcript.speakerTurns.count : 0
      #expect(Self.words(transcript.text).count == Self.words(transcript.plainText).count + 2 * labels, "\(context)")
      #expect(transcript.speakerTurns.flatMap { Self.words($0.text) } == Self.words(transcript.plainText), "\(context)")
    }
  }

  @Test("with several speakers each change of speaker is one labelled turn; with one, no labels")
  func speakerTurns() {
    var rng = Seeded(name: "LiveTranscript.speakers")
    for _ in 0..<3_000 {
      let session = Self.session(&rng)
      var transcript = LiveTranscript()
      session.updates.forEach { transcript.apply($0) }
      let spoken = Self.spoken(session.settled)
      let turns = transcript.speakerTurns
      let context = "\(session.updates)"
      if SpeakerTurn.isMultiSpeaker(spoken.map(\.speaker)) {
        #expect(zip(turns, turns.dropFirst()).allSatisfy { $0.speaker != $1.speaker }, "\(context)")
        #expect(transcript.text == SpeakerTurn.labelled(turns), "\(context)")
      } else {
        #expect(turns.count == spoken.count && turns.allSatisfy { $0.speaker == nil }, "\(context)")
        #expect(transcript.text == transcript.plainText, "\(context)")
      }
    }
  }

  @Test("a final clears its own partial, and only its own")
  func partialCleared() {
    var rng = Seeded(name: "LiveTranscript.partial")
    for _ in 0..<3_000 {
      let session = Self.session(&rng)
      var transcript = LiveTranscript()
      var current: LiveTurn?
      for update in session.updates {
        transcript.apply(update)
        if !update.isFinal {
          current = update
        } else if current?.order == update.order {
          current = nil
        }
        #expect(transcript.partial == current?.transcript.trimmedNonEmpty(), "after \(update)")
      }
    }
  }
}
