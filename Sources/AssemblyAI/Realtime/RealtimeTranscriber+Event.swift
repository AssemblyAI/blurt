import Foundation

extension RealtimeTranscriber {
  /// One server message — only the fields read. `Turn`'s are flattened into
  /// `turn` and `Error`'s carry their message in `error`; `Begin` and
  /// anything else carry neither.
  struct Event: Decodable {
    enum CodingKeys: String, CodingKey {
      case type
      case turnOrder = "turn_order"
      case transcript
      case endOfTurn = "end_of_turn"
      case speakerLabel = "speaker_label"
      case error
    }

    let type: String
    let turn: RealtimeTurn?
    let error: String?

    init(from decoder: any Decoder) throws {
      let container = try decoder.container(keyedBy: CodingKeys.self)
      type = try container.decode(String.self, forKey: .type)
      switch type {
      case "Turn":
        turn = RealtimeTurn(
          order: try container.decode(Int.self, forKey: .turnOrder),
          transcript: try container.decodeIfPresent(String.self, forKey: .transcript) ?? "",
          isFinal: try container.decodeIfPresent(Bool.self, forKey: .endOfTurn) ?? false,
          speaker: try container.decodeIfPresent(String.self, forKey: .speakerLabel)
        )
        error = nil

      case "Error":
        turn = nil
        error = try container.decodeIfPresent(String.self, forKey: .error)

      default:
        turn = nil
        error = nil
      }
    }
  }

  func handleReceiveText(_ text: String) -> Bool {
    guard let event = try? decoder.decode(Event.self, from: Data(text.utf8)) else {
      return true
    }
    switch event.type {
    case "Turn":
      if let turn = event.turn { turnFeed.yield(turn) }

    case "Termination":
      didTerminate = true
      releaseTerminationWait()
      turnFeed.finish()

    case "Error":
      // Streaming v3 follows Error with a generic close reason; surface this text first.
      if let serverError = event.error, !serverError.isEmpty {
        close(error: RealtimeError.connection(serverError))
        return false
      }

    default:
      break
    }
    return true
  }
}
