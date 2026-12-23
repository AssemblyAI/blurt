/// The word lists beside the model: what counts as a real word, and which real
/// words a typed run of letters could have been meant as.
nonisolated extension NextPiece {
  /// How many letters must be added, dropped, changed or swapped with a
  /// neighbour to turn one word into the other.
  static func edits(_ first: String, _ second: String) -> Int {
    let from = Array(first)
    let onto = Array(second)
    var rows = [Array(0...onto.count)]
    for row in from.indices.map({ $0 + 1 }) {
      var line = [row]
      for column in onto.indices.map({ $0 + 1 }) {
        let changed = rows[row - 1][column - 1] + (from[row - 1] == onto[column - 1] ? 0 : 1)
        var best = min(rows[row - 1][column] + 1, line[column - 1] + 1, changed)
        if row > 1, column > 1, from[row - 1] == onto[column - 2], from[row - 2] == onto[column - 1] {
          best = min(best, rows[row - 2][column - 2] + 1)
        }
        line.append(best)
      }
      rows.append(line)
    }
    return rows[from.count][onto.count]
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
    func whole(_ word: Substring) -> Bool {
      (word.count > 1 || word == "a" || word == "i") && known.contains(String(word))
    }
    func readings(_ rest: Substring, left: Int) -> [[String]] {
      var found: [[String]] = whole(rest) ? [[String(rest)]] : []
      guard
        left > 1,
        rest.count > 1  // mutate-ok: one letter has no place to cut, so the loop below is empty
      else {
        return found
      }
      for cut in 1..<rest.count {
        let head = rest.prefix(cut)
        guard whole(head) else {
          continue
        }
        let tail = rest.dropFirst(cut)
        var tails = readings(tail, left: left - 1)
        if let struck = tail.first, "cvbnm".contains(struck) { tails += readings(tail.dropFirst(), left: left - 1) }
        found += tails.map { [String(head)] + $0 }
      }
      return found
    }
    return readings(Substring(typed), left: parts).filter { $0.count > 1 }
  }
}
