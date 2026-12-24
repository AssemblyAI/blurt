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
  private static let missed = 0.015
  private static let missedFirst = 0.008
  private static let added = 0.003
  private static let adjacentAdded = 0.035
  private static let doubled = 0.006
  private static let swapped = 0.045
  /// A shifted finger tapping a double letter twice ("cakk" -> "call", "wikk" -> "will").
  private static let doubleShift = 0.35
  /// A single letter sliding across two positions ("fomr" -> "from", "fuschia" -> "fuchsia").
  private static let slide = 0.012
  /// Common phonetic consonant substitutions on longer words ("fransisco" -> "francisco").
  private static let phonetic = 0.015
  /// An apostrophe is left out far more often than a letter is.
  private static let unmarked = 0.4
  /// A key struck nowhere near the one aimed for.
  private static let stray = 0.01
  private static let apostrophe = UInt8(ascii: "'")

  /// Empirical off-diagonal substitution rates (permille) from phone typing (typing37k train fold).
  private static let empiricalSwaps: [Int: String] = [
    0: "e:425 s:212 o:137 q:128 w:37 i:16 u:11 z:9 n:9 y:5",
    1: "v:431 n:293 h:144 d:54 p:36 m:12 g:6 s:6 j:6 k:6 r:6",
    2: "v:400 x:336 s:149 a:26 n:21 f:17 g:13 o:13 d:9",
    3: "s:559 f:226 t:45 r:34 g:34 x:27 e:22 p:12 c:11 n:9 z:5",
    4: "r:364 w:308 a:135 d:49 s:45 i:31 o:24 l:12 t:9 y:8 u:5",
    5: "d:371 g:269 s:118 t:75 r:70 c:32 n:16 e:11 h:11 w:5 j:5 l:5 o:5 p:5",
    6: "h:409 f:295 v:100 d:57 c:39 q:28 t:21 e:11 b:11 k:7 o:7",
    7: "g:421 j:331 b:143 n:22 y:15 w:13 u:13 r:11 t:9 l:9 k:7",
    8: "o:434 u:341 j:83 k:37 l:36 e:28 a:21 t:13",
    9: "h:448 k:276 n:103 i:103 f:34 t:34",
    10: "l:322 j:281 m:99 h:64 o:53 g:41 n:35 e:35 d:29 t:18 i:18 b:6",
    11: "k:651 p:93 m:70 i:52 o:47 r:41 e:23 n:12 w:6 s:6",
    12: "n:844 k:93 l:24 w:10 e:10 c:7",
    13: "m:425 b:418 s:26 t:25 j:20 r:14 c:13 k:11 h:7 l:6 a:6 f:6 u:6 i:6",
    14: "i:626 p:183 k:86 a:30 l:25 e:22 u:10",
    15: "o:775 l:171 t:17 f:8 m:8",
    16: "w:846 a:77 g:77",
    17: "t:471 e:405 f:36 d:27 s:22 n:8 y:5 p:5 l:5",
    18: "a:520 d:303 z:33 t:27 e:25 c:25 n:18 r:17 w:9",
    19: "y:392 r:366 g:78 f:42 s:30 d:25 i:21 n:10 e:8 l:7 w:7",
    20: "i:561 y:291 h:59 o:36 j:23 e:18 a:9",
    21: "c:532 b:363 r:29 n:23 w:23 g:12 x:12 t:6",
    22: "e:632 q:149 s:67 t:48 h:37 a:26 m:11 r:7",
    23: "c:696 s:130 z:87 t:43 k:22 d:22",
    24: "t:500 u:267 h:82 g:48 e:40 i:20 n:10 r:8 d:8 w:6",
    25: "x:600 s:200 c:200",
  ]

  /// For each ASCII lowercase key aimed at (0..<26), the chance of striking each key (0..<26).
  private let struck: [Double]
  /// A letter doubled, or a double typed once, is a spelling habit more than a slip.
  private let twin: Double
  /// One vowel spelled for another or added ("seperate"): also a spelling habit.
  private let vowel: Double
  /// Two adjacent vowels swapped ("wierd", "recieve", "freind"): a stronger spelling habit.
  private let vowelSwap: Double

  /// `spread` is how far a thumb lands from a key's centre, in key widths.
  init(spread: Double, twin: Double, vowel: Double = 0, vowelSwap: Double? = nil, empiricalBlend: Double = 0.4) {
    self.twin = twin
    self.vowel = vowel
    self.vowelSwap = vowelSwap ?? max(vowel * 4, Self.swapped)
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
      if empiricalBlend > 0, let spec = Self.empiricalSwaps[aimed] {
        Self.blendEmpirical(spec, into: &table, aimed: aimed, weight: empiricalBlend)
      }
    }
    struck = table
  }

  private static func blendEmpirical(_ spec: String, into table: inout [Double], aimed: Int, weight: Double) {
    var emp = [Double](repeating: 0, count: 26)
    for item in spec.split(separator: " ") {
      let parts = item.split(separator: ":")
      if parts.count == 2, let byte = parts[0].utf8.first, byte >= 97, byte <= 122, let val = Double(parts[1]) {
        emp[Int(byte - 97)] = val / 1_000.0
      }
    }
    let rowBase = aimed * 26
    let pSame = table[rowBase + aimed]
    let pErr = max(1 - pSame, 1e-9)
    for hit in 0..<26 where hit != aimed {
      let gCond = table[rowBase + hit] / pErr
      let eCond = emp[hit] * 0.96 + 0.04 / 25.0
      table[rowBase + hit] = pErr * ((1 - weight) * gCond + weight * eCond)
    }
  }

  private static func isVowel(_ byte: UInt8) -> Bool {
    byte == 97 || byte == 101 || byte == 105 || byte == 111 || byte == 117
  }

  private static func isPhoneticPair(_ aimed: UInt8, _ hit: UInt8) -> Bool {
    (aimed == 99 && (hit == 115 || hit == 107))
      || (aimed == 115 && (hit == 99 || hit == 122))
      || (aimed == 122 && hit == 115)
      || (aimed == 107 && hit == 99)
  }

  private static func isSlide(_ aimed: [UInt8], _ hit: [UInt8], row: Int, column: Int) -> Bool {
    guard row > 2, column > 2 else {
      return false
    }
    let a = aimed[row - 3]
    let b = aimed[row - 2]
    let c = aimed[row - 1]
    let x = hit[column - 3]
    let y = hit[column - 2]
    let z = hit[column - 1]
    if a == x, b == y, c == z {
      return false
    }
    return (a == y && b == z && c == x) || (a == z && b == x && c == y)
  }

  private func struckOrZero(_ aimed: UInt8, _ hit: UInt8) -> Double {
    guard aimed >= 97, aimed <= 122, hit >= 97, hit <= 122 else {
      return 0
    }
    return struck[Int(aimed - 97) * 26 + Int(hit - 97)]
  }

  private func substitutionChance(aimed key: UInt8, hit letter: UInt8, longWord: Bool) -> Double {
    var chance =
      (key >= 97 && key <= 122 && letter >= 97 && letter <= 122)
      ? struck[Int(key - 97) * 26 + Int(letter - 97)]
      : (key == letter ? 1 : Self.stray / 26)
    guard key != letter, longWord else {
      return chance
    }
    if Self.isVowel(key), Self.isVowel(letter) {
      chance = max(chance, vowel)
    } else if Self.isPhoneticPair(key, letter) {
      chance = max(chance, Self.phonetic)
    }
    return chance
  }

  private func missWeight(in aimed: [UInt8], row: Int) -> Double {
    let key = aimed[row - 1]
    if key == Self.apostrophe {
      return Self.unmarked
    }
    let paired = (row > 1 && aimed[row - 2] == key) || (row < aimed.count && aimed[row] == key)
    let silent =
      (key == 115 && row > 1 && (aimed[row - 2] == 99 || aimed[row - 2] == 110)
        && row < aimed.count && aimed[row] == 99)
      || (key == 110 && row > 1 && aimed[row - 2] == 114 && row < aimed.count && aimed[row] == 109)
    let baseMiss = row == 1 ? Self.missedFirst : Self.missed
    return paired || silent ? max(baseMiss, twin) : baseMiss
  }

  private func matchContribution(
    chances: [Double], aimed: [UInt8], hit: [UInt8], row: Int, column: Int
  ) -> Double {
    let stride = hit.count + 1
    let prevRowBase = (row - 1) * stride
    let prev2RowBase = prevRowBase - stride
    let key = aimed[row - 1]
    let letter = hit[column - 1]
    let bothVowels = Self.isVowel(key) && Self.isVowel(letter)
    let chance = substitutionChance(aimed: key, hit: letter, longWord: aimed.count >= 5)
    var total = chances[prevRowBase + column - 1] * chance
    if column > 1, hit[column - 2] == letter {
      total += chances[prevRowBase + column - 2] * max(Self.doubled, twin) * chance
    }
    if row > 1, column > 1, hit[column - 2] == key, key != letter, letter == aimed[row - 2] {
      total += chances[prev2RowBase + column - 2] * max(Self.swapped, bothVowels ? vowelSwap : 0)
    }
    if row > 1, column > 1, aimed[row - 2] == key, hit[column - 2] == letter, key != letter {
      total += chances[prev2RowBase + column - 2] * (Self.doubleShift * chance)
    }
    if Self.isSlide(aimed, hit, row: row, column: column) {
      total += chances[prev2RowBase - stride + column - 3] * Self.slide
    }
    return total
  }

  /// The log-probability of these letters from a thumb typing this word.
  func score(of typed: String, meaning word: String) -> Float {
    let hit = Array(typed.utf8)
    let aimed = Array(word.utf8)
    let stride = hit.count + 1
    var chances = [Double](repeating: 0, count: (aimed.count + 1) * stride)
    chances[0] = 1
    let addedPerKey = Self.added / 26
    for row in 0...aimed.count {
      let rowBase = row * stride
      let prevRowBase = rowBase - stride
      let miss = row > 0 ? missWeight(in: aimed, row: row) : 0
      for column in 0...hit.count {
        var total = chances[rowBase + column]
        if row > 0, column > 0 {
          total += matchContribution(chances: chances, aimed: aimed, hit: hit, row: row, column: column)
        }
        if row > 0 {
          total += chances[prevRowBase + column] * miss
        }
        if column > 0 {
          let letter = hit[column - 1]
          let spelled = Self.isVowel(letter) ? vowel / 5 : 0
          let nearPrev = row > 0 ? struckOrZero(aimed[row - 1], letter) : 0
          let nearNext = row < aimed.count ? struckOrZero(aimed[row], letter) : 0
          let grazed = max(nearPrev, nearNext) * Self.adjacentAdded
          total += chances[rowBase + column - 1] * max(addedPerKey, spelled, grazed)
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
      for or|was as|that than|them then|with will|have gave|can cab|just must|what that|when then|\
      lets let's|id i'd|shed she'd|been bean|meet meat|you toy|my mu|for fir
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
