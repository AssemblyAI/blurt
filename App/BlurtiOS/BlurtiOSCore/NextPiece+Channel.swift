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
  private static let apostrophe = UInt8(ascii: "'")

  /// For each ASCII lowercase key aimed at (0..<26), the chance of striking each key (0..<26).
  private let struck: [Double]
  /// A letter doubled, or a double typed once, is a spelling habit more than a slip.
  private let twin: Double
  /// One vowel spelled for another, added, or swapped with the next ("seperate", "wierd"):
  /// also a spelling habit.
  private let vowel: Double

  /// `spread` is how far a thumb lands from a key's centre, in key widths.
  init(spread: Double, twin: Double, vowel: Double = 0) {
    self.twin = twin
    self.vowel = vowel
    var spots = [(x: Double, y: Double)](repeating: (0, 0), count: 26)
    for (line, row) in Self.rows.enumerated() {
      for (column, byte) in row.keys.utf8.enumerated() {
        spots[Int(byte - 97)] = (x: Double(column) + row.offset, y: 1.4 * Double(line))
      }
    }
    var table = [Double](repeating: 0, count: 26 * 26)
    let denom = 2 * spread * spread
    for aimed in 0..<26 {
      let centre = spots[aimed]
      var total = 0.0
      for spotIndex in 0..<26 {
        let spot = spots[spotIndex]
        let across = centre.x - spot.x
        let down = centre.y - spot.y
        let weight = exp(-(across * across + down * down) / denom)
        table[aimed * 26 + spotIndex] = weight
        total += weight
      }
      let scale = (1 - Self.stray) / total
      let base = Self.stray / 26
      for spotIndex in 0..<26 {
        table[aimed * 26 + spotIndex] = table[aimed * 26 + spotIndex] * scale + base
      }
    }
    struck = table
  }

  private static func isVowel(_ byte: UInt8) -> Bool {
    byte == 97 || byte == 101 || byte == 105 || byte == 111 || byte == 117
  }

  /// The log-probability of these letters from a thumb typing this word.
  func score(of typed: String, meaning word: String) -> Float {
    let hit = Array(typed.utf8)
    let aimed = Array(word.utf8)
    let stride = hit.count + 1
    var chances = [Double](repeating: 0, count: (aimed.count + 1) * stride)
    chances[0] = 1
    let strayPerKey = Self.stray / 26
    let addedPerKey = Self.added / 26
    let doubledWeight = max(Self.doubled, twin)
    let missedPairedWeight = max(Self.missed, twin)
    for row in 0...aimed.count {
      let rowBase = row * stride
      let prevRowBase = rowBase - stride
      let prev2RowBase = prevRowBase - stride
      let key: UInt8 = row > 0 ? aimed[row - 1] : 0
      let keyIndex = (key >= 97 && key <= 122) ? Int(key - 97) : -1
      let keyIsVowel = row > 0 && Self.isVowel(key)
      let keyPaired = row > 0 && ((row > 1 && aimed[row - 2] == key) || (row < aimed.count && aimed[row] == key))
      let missWeight = key == Self.apostrophe ? Self.unmarked : (keyPaired ? missedPairedWeight : Self.missed)
      for column in 0...hit.count {
        var total = chances[rowBase + column]
        if row > 0, column > 0 {
          let letter = hit[column - 1]
          let letterIndex = (letter >= 97 && letter <= 122) ? Int(letter - 97) : -1
          let both = keyIsVowel && Self.isVowel(letter)
          var chance =
            (keyIndex >= 0 && letterIndex >= 0)
            ? struck[keyIndex * 26 + letterIndex]
            : (key == letter ? 1 : strayPerKey)
          if key != letter, both { chance = max(chance, vowel) }
          total += chances[prevRowBase + column - 1] * chance
          if column > 1, hit[column - 2] == letter {
            total += chances[prevRowBase + column - 2] * doubledWeight * chance
          }
          if row > 1, column > 1, hit[column - 2] == key, key != letter, letter == aimed[row - 2] {
            total += chances[prev2RowBase + column - 2] * max(Self.swapped, both ? vowel : 0)
          }
        }
        if row > 0 {
          total += chances[prevRowBase + column] * missWeight
        }
        if column > 0 {
          let spelled = Self.isVowel(hit[column - 1]) ? vowel / 5 : 0
          total += chances[rowBase + column - 1] * max(addedPerKey, spelled)
        }
        chances[rowBase + column] = total
      }
    }
    return Float(log(max(chances[aimed.count * stride + hit.count], 1e-300)))
  }
}

nonisolated extension NextPiece {
  /// Real words often typed for one another: each is always tried in the other's place.
  static let confusions: [String: Set<String>] = {
    let groups = """
      there their they're|your you're you|its it's|then than|to too two|from form|of off|were where we're|in on|\
      is it if|if of|and an|the they then|want went|who how|does dose|lose loose|no not now know|our out or|\
      as at|he the she|me my be|so do to|well we'll will|ill i'll|wed we'd|hell he'll|shell she'll|\
      id i'd|lets let's|shed she'd|hed he'd|\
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
