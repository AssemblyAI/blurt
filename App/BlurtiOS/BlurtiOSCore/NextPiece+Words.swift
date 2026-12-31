/// The word lists beside the model: what counts as a real word, and which real
/// words a typed run of letters could have been meant as.
nonisolated extension NextPiece {
  /// How many letters must be added, dropped, changed or swapped with a
  /// neighbour to turn one word into the other.
  static func edits(_ first: String, _ second: String) -> Int {
    if first == second {
      return 0
    }
    let from = Array(first.utf8)
    let onto = Array(second.utf8)
    if from.isEmpty {
      return onto.count
    }
    if onto.isEmpty {
      return from.count
    }
    let width = onto.count + 1
    var prev2 = [Int](repeating: 0, count: width)
    var prev1 = Array(0...onto.count)
    var curr = [Int](repeating: 0, count: width)
    for row in 1...from.count {
      curr[0] = row
      let a = from[row - 1]
      // No letter precedes the first, so nothing swaps with it.
      let aPrev: UInt8? = row > 1 ? from[row - 2] : nil
      for col in 1...onto.count {
        let b = onto[col - 1]
        let changed = prev1[col - 1] + (a == b ? 0 : 1)
        var best = min(prev1[col] + 1, curr[col - 1] + 1, changed)
        if col > 1, a == onto[col - 2], aPrev == b {
          best = min(best, prev2[col - 2] + 1)
        }
        curr[col] = best
      }
      swap(&prev2, &prev1)
      swap(&prev1, &curr)
    }
    return prev1[onto.count]
  }

  /// Real words one letter edit away, commonest first. Keep only dictionary
  /// hits as we go, since almost all candidate spellings are discarded.
  func neighbours(of word: String) -> [String] {
    let spelled = Array(word)
    var found: [String: Int] = [:]
    func consider(_ candidate: String) {
      if let rank = real[candidate], candidate != word,
        candidate.first != "'"  // mutate-ok: a guard for a later list; no bundled word starts with one
      {
        found[candidate] = rank
      }
    }
    for cut in 0...spelled.count {
      let head = String(spelled[..<cut])
      let tail = spelled[cut...]
      let suffix = String(tail)
      let remainder = String(tail.dropFirst())
      if let struck = tail.first {
        consider(head + remainder)
        if let next = tail.dropFirst().first {
          consider(head + String(next) + String(struck) + String(tail.dropFirst(2)))
        }
      }
      for letter in "abcdefghijklmnopqrstuvwxyz'" {
        let prefix = head + String(letter)
        if !tail.isEmpty { consider(prefix + remainder) }
        consider(prefix + suffix)
      }
    }
    return found.sorted { $0.value < $1.value }.map(\.key)  // mutate-ok: every rank is distinct
  }

  /// Ways to read one typed run as two or three listed words: a missed Space,
  /// or a letter beside the space bar struck in its place.
  func splits(of typed: String, parts: Int = 3) -> [[String]] {
    func resolved(_ word: Substring) -> String? {
      let text = String(word)
      if let contracted = KeyboardSuggestions.contractions[text], known.contains(contracted) {
        return contracted
      }
      let isWord =
        word.count > 1  // mutate-ok: a guard for a later list; "a" and "i" are the only bundled letters
        || word == "a" || word == "i"
      return isWord && known.contains(text) ? text : nil
    }
    func readings(_ rest: Substring, left: Int) -> [[String]] {
      var found: [[String]] = resolved(rest).map { [[$0]] } ?? []
      guard
        left > 1,
        rest.count > 1  // mutate-ok: one letter has no place to cut, so the loop below is empty
      else {
        return found
      }
      for cut in 1..<rest.count {
        guard let head = resolved(rest.prefix(cut)) else {
          continue
        }
        let tail = rest.dropFirst(cut)
        var tails = readings(tail, left: left - 1)
        if let struck = tail.first, "cvbnm".contains(struck) { tails += readings(tail.dropFirst(), left: left - 1) }
        found += tails.map { [head] + $0 }
      }
      return found
    }
    return readings(Substring(typed), left: parts).filter { $0.count > 1 }
  }
}
