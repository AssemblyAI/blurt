// mutate-not-target: the typing channel's probabilities, tuned on the typing study; no single value is asserted.
import Darwin

/// How likely a thumb aiming for one word types another: each key struck near
/// its centre, with now and then a letter missed, doubled, added or swapped
/// with its neighbour. `Channel` in evals/keyboard-usage/training/piece_bench.py
/// is the same arithmetic in Python.
nonisolated struct TypingChannel {
  private static let rows: [(keys: String, offset: Double)] = [
    ("qwertyuiop", 0), ("asdfghjkl", 0.5), ("zxcvbnm", 1.5),
  ]
  private static let missed = 0.01
  private static let added = 0.003
  private static let doubled = 0.006
  private static let swapped = 0.006
  /// An apostrophe is left out far more often than a letter is.
  private static let unmarked = 0.4
  /// A key struck nowhere near the one aimed for.
  private static let stray = 0.01
  private static let vowels: Set<Character> = ["a", "e", "i", "o", "u"]

  /// For each key aimed at, the chance of striking each key.
  private let struck: [Character: [Character: Double]]
  /// A letter doubled, or a double typed once, is a spelling habit more than a slip.
  private let twin: Double
  /// One vowel spelled for another, added, or swapped with the next ("seperate", "wierd"):
  /// also a spelling habit.
  private let vowel: Double

  /// `spread` is how far a thumb lands from a key's centre, in key widths.
  init(spread: Double, twin: Double, vowel: Double = 0) {
    self.twin = twin
    self.vowel = vowel
    var spots: [Character: (x: Double, y: Double)] = [:]
    for (line, row) in Self.rows.enumerated() {
      for (column, key) in row.keys.enumerated() {
        spots[key] = (x: Double(column) + row.offset, y: 1.4 * Double(line))
      }
    }
    var table: [Character: [Character: Double]] = [:]
    for (aimed, centre) in spots {
      let weights = spots.mapValues { spot in
        let across = centre.x - spot.x
        let down = centre.y - spot.y
        return exp(-(across * across + down * down) / (2 * spread * spread))
      }
      let total = weights.values.reduce(0, +)
      table[aimed] = weights.mapValues { (1 - Self.stray) * $0 / total + Self.stray / 26 }
    }
    struck = table
  }

  /// The log-probability of these letters from a thumb typing this word.
  func score(of typed: String, meaning word: String) -> Float {
    let hit = Array(typed)
    let aimed = Array(word)
    var chances = [[Double]](repeating: [Double](repeating: 0, count: hit.count + 1), count: aimed.count + 1)
    chances[0][0] = 1
    for row in 0...aimed.count {
      for column in 0...hit.count {
        var total = chances[row][column]
        if row > 0, column > 0 {
          let key = aimed[row - 1]
          let letter = hit[column - 1]
          let both = Self.vowels.contains(key) && Self.vowels.contains(letter)
          var chance = struck[key]?[letter] ?? (key == letter ? 1 : Self.stray / 26)
          if key != letter, both { chance = max(chance, vowel) }
          total += chances[row - 1][column - 1] * chance
          if column > 1, hit[column - 2] == letter {
            total += chances[row - 1][column - 2] * max(Self.doubled, twin) * chance
          }
          if row > 1, column > 1, hit[column - 2] == key, key != letter, letter == aimed[row - 2] {
            total += chances[row - 2][column - 2] * max(Self.swapped, both ? vowel : 0)
          }
        }
        if row > 0 {
          let key = aimed[row - 1]
          let paired = (row > 1 && aimed[row - 2] == key) || (row < aimed.count && aimed[row] == key)
          total +=
            chances[row - 1][column] * (key == "'" ? Self.unmarked : paired ? max(Self.missed, twin) : Self.missed)
        }
        if column > 0 {
          let spelled = Self.vowels.contains(hit[column - 1]) ? vowel / 5 : 0
          total += chances[row][column - 1] * max(Self.added / 26, spelled)
        }
        chances[row][column] = total
      }
    }
    return Float(log(max(chances[aimed.count][hit.count], 1e-300)))
  }
}

nonisolated extension NextPiece {
  /// Real words often typed for one another: each is always tried in the other's place.
  static let confusions: [String: Set<String>] = {
    let groups = """
      there their they're|your you're you|its it's|then than|to too two|from form|of off|were where we're|in on|\
      is it if|if of|and an|the they then|want went|who how|does dose|lose loose|no not now know|our out or|\
      as at|he the she|me my be|so do to|well we'll will|ill i'll|wed we'd|hell he'll|shell she'll|\
      quite quiet|thing think|on one|a an|this these those thus|has had his|bit but|week weak|here hear|\
      for or|was as|that than|them then|with will|have gave|can cab|just must|what that|when then
      """
    var table: [String: Set<String>] = [:]
    for group in groups.split(separator: "|") {
      let words = group.split(separator: " ").map(String.init)
      for word in words { table[word, default: []].formUnion(words.filter { $0 != word }) }
    }
    return table
  }()

  /// The real words a thumb most plausibly meant, by the slips alone and how common each is.
  func meant(by typed: String, among neighbours: [String], through channel: TypingChannel, keep: Int) -> [String] {
    neighbours
      .map { word in
        (word: word, score: channel.score(of: typed, meaning: word) - 0.5 * log(Float((real[word] ?? real.count) + 2)))
      }
      .sorted { $0.score > $1.score }
      .prefix(keep)
      .map(\.word)
  }
}
