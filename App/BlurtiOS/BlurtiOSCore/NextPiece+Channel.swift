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
  private static let vowels: Set<Character> = ["a", "e", "i", "o", "u"]

  /// Empirical off-diagonal substitution rates (permille) from phone typing (typing37k train fold).
  private static let empiricalSwaps: [Character: String] = [
    "a": "e:425 s:212 o:137 q:128 w:37 i:16 u:11 z:9 n:9 y:5",
    "b": "v:431 n:293 h:144 d:54 p:36 m:12 g:6 s:6 j:6 k:6 r:6",
    "c": "v:400 x:336 s:149 a:26 n:21 f:17 g:13 o:13 d:9",
    "d": "s:559 f:226 t:45 r:34 g:34 x:27 e:22 p:12 c:11 n:9 z:5",
    "e": "r:364 w:308 a:135 d:49 s:45 i:31 o:24 l:12 t:9 y:8 u:5",
    "f": "d:371 g:269 s:118 t:75 r:70 c:32 n:16 e:11 h:11 w:5 j:5 l:5 o:5 p:5",
    "g": "h:409 f:295 v:100 d:57 c:39 q:28 t:21 e:11 b:11 k:7 o:7",
    "h": "g:421 j:331 b:143 n:22 y:15 w:13 u:13 r:11 t:9 l:9 k:7",
    "i": "o:434 u:341 j:83 k:37 l:36 e:28 a:21 t:13",
    "j": "h:448 k:276 n:103 i:103 f:34 t:34",
    "k": "l:322 j:281 m:99 h:64 o:53 g:41 n:35 e:35 d:29 t:18 i:18 b:6",
    "l": "k:651 p:93 m:70 i:52 o:47 r:41 e:23 n:12 w:6 s:6",
    "m": "n:844 k:93 l:24 w:10 e:10 c:7",
    "n": "m:425 b:418 s:26 t:25 j:20 r:14 c:13 k:11 h:7 l:6 a:6 f:6 u:6 i:6",
    "o": "i:626 p:183 k:86 a:30 l:25 e:22 u:10",
    "p": "o:775 l:171 t:17 f:8 m:8",
    "q": "w:846 a:77 g:77",
    "r": "t:471 e:405 f:36 d:27 s:22 n:8 y:5 p:5 l:5",
    "s": "a:520 d:303 z:33 t:27 e:25 c:25 n:18 r:17 w:9",
    "t": "y:392 r:366 g:78 f:42 s:30 d:25 i:21 n:10 e:8 l:7 w:7",
    "u": "i:561 y:291 h:59 o:36 j:23 e:18 a:9",
    "v": "c:532 b:363 r:29 n:23 w:23 g:12 x:12 t:6",
    "w": "e:632 q:149 s:67 t:48 h:37 a:26 m:11 r:7",
    "x": "c:696 s:130 z:87 t:43 k:22 d:22",
    "y": "t:500 u:267 h:82 g:48 e:40 i:20 n:10 r:8 d:8 w:6",
    "z": "x:600 s:200 c:200",
  ]

  /// For each key aimed at, the chance of striking each key.
  private let struck: [Character: [Character: Double]]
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
      let gauss = weights.mapValues { (1 - Self.stray) * $0 / total + Self.stray / 26 }
      if empiricalBlend > 0, let spec = Self.empiricalSwaps[aimed] {
        var emp: [Character: Double] = [:]
        for item in spec.split(separator: " ") {
          let parts = item.split(separator: ":")
          if parts.count == 2, let ch = parts[0].first, let val = Double(parts[1]) {
            emp[ch] = val / 1_000.0
          }
        }
        let pSame = gauss[aimed] ?? 0.5
        let pErr = max(1 - pSame, 1e-9)
        var blended: [Character: Double] = [:]
        for hit in spots.keys {
          if hit == aimed {
            blended[hit] = pSame
          } else {
            let gCond = (gauss[hit] ?? 0) / pErr
            let eCond = (emp[hit] ?? 0) * 0.96 + 0.04 / 25.0
            blended[hit] = pErr * ((1 - empiricalBlend) * gCond + empiricalBlend * eCond)
          }
        }
        table[aimed] = blended
      } else {
        table[aimed] = gauss
      }
    }
    struck = table
  }

  private static func isPhoneticPair(_ aimed: Character, _ hit: Character) -> Bool {
    (aimed == "c" && (hit == "s" || hit == "k"))
      || (aimed == "s" && (hit == "c" || hit == "z"))
      || (aimed == "z" && hit == "s")
      || (aimed == "k" && hit == "c")
  }

  private static func isSlide(_ aimed: [Character], _ hit: [Character], row: Int, column: Int) -> Bool {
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

  private func substitutionChance(aimed key: Character, hit letter: Character, longWord: Bool) -> Double {
    var chance = struck[key]?[letter] ?? (key == letter ? 1 : Self.stray / 26)
    guard key != letter, longWord else {
      return chance
    }
    if Self.vowels.contains(key), Self.vowels.contains(letter) {
      chance = max(chance, vowel)
    } else if Self.isPhoneticPair(key, letter) {
      chance = max(chance, Self.phonetic)
    }
    return chance
  }

  private func matchContribution(
    chances: [[Double]], aimed: [Character], hit: [Character], row: Int, column: Int
  ) -> Double {
    let key = aimed[row - 1]
    let letter = hit[column - 1]
    let bothVowels = Self.vowels.contains(key) && Self.vowels.contains(letter)
    let chance = substitutionChance(aimed: key, hit: letter, longWord: aimed.count >= 5)
    var total = chances[row - 1][column - 1] * chance
    if column > 1, hit[column - 2] == letter {
      total += chances[row - 1][column - 2] * max(Self.doubled, twin) * chance
    }
    if row > 1, column > 1, hit[column - 2] == key, key != letter, letter == aimed[row - 2] {
      total += chances[row - 2][column - 2] * max(Self.swapped, bothVowels ? vowelSwap : 0)
    }
    if row > 1, column > 1, aimed[row - 2] == key, hit[column - 2] == letter, key != letter {
      total += chances[row - 2][column - 2] * (Self.doubleShift * chance)
    }
    if Self.isSlide(aimed, hit, row: row, column: column) {
      total += chances[row - 3][column - 3] * Self.slide
    }
    return total
  }

  private func missRate(in aimed: [Character], row: Int) -> Double {
    let key = aimed[row - 1]
    if key == "'" {
      return Self.unmarked
    }
    let paired = (row > 1 && aimed[row - 2] == key) || (row < aimed.count && aimed[row] == key)
    let silent =
      (key == "s" && row > 1 && (aimed[row - 2] == "c" || aimed[row - 2] == "n")
        && row < aimed.count && aimed[row] == "c")
      || (key == "n" && row > 1 && aimed[row - 2] == "r" && row < aimed.count && aimed[row] == "m")
    let baseMiss = row == 1 ? Self.missedFirst : Self.missed
    return paired || silent ? max(baseMiss, twin) : baseMiss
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
          total += matchContribution(chances: chances, aimed: aimed, hit: hit, row: row, column: column)
        }
        if row > 0 {
          total += chances[row - 1][column] * missRate(in: aimed, row: row)
        }
        if column > 0 {
          let letter = hit[column - 1]
          let spelled = Self.vowels.contains(letter) ? vowel / 5 : 0
          let nearPrev = row > 0 ? (struck[aimed[row - 1]]?[letter] ?? 0) : 0
          let nearNext = row < aimed.count ? (struck[aimed[row]]?[letter] ?? 0) : 0
          let grazed = max(nearPrev, nearNext) * Self.adjacentAdded
          total += chances[row][column - 1] * max(Self.added / 26, spelled, grazed)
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
