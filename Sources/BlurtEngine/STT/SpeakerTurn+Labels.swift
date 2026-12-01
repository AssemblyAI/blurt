extension SpeakerTurn {
  /// Whether `speaker` is the label the realtime stream gives a turn it
  /// couldn't attribute.
  public static func isUnattributed(_ speaker: String) -> Bool {
    speaker.uppercased() == "UNKNOWN"
  }

  /// What a turn's speaker label reads as: "Speaker A", or "Unknown speaker".
  public static func displayName(of speaker: String) -> String {
    isUnattributed(speaker) ? "Unknown speaker" : "Speaker \(speaker)"
  }

  /// Each attributed speaker's place in order of first appearance — 0, 1,
  /// 2… — for a host to pick a colour by. Unattributed turns take none.
  public static func speakerOrder(in turns: [Self]) -> [String: Int] {
    var order: [String: Int] = [:]
    for speaker in turns.compactMap(\.speaker) where order[speaker] == nil && !isUnattributed(speaker) {
      order[speaker] = order.count
    }
    return order
  }
}
