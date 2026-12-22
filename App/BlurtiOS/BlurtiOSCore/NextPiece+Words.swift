import Foundation

/// The word lists beside the model: what counts as a real word, and which real
/// words a typed run of letters could have been meant as.
extension NextPiece {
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

  /// The commonest real words one letter edit from this one, leaving out `besides`.
  func neighbours(of word: String, besides: Set<String>, keep: Int) -> [String] {
    let spelled = Array(word)
    var found: Set<String> = []
    for cut in 0...spelled.count {
      let head = String(spelled[..<cut])
      let tail = spelled[cut...]
      if let struck = tail.first {
        found.insert(head + String(tail.dropFirst()))
        if let next = tail.dropFirst().first {
          found.insert(head + String(next) + String(struck) + String(tail.dropFirst(2)))
        }
      }
      for letter in "abcdefghijklmnopqrstuvwxyz'" {
        if !tail.isEmpty { found.insert(head + String(letter) + String(tail.dropFirst())) }
        found.insert(head + String(letter) + String(tail))
      }
    }
    return
      found
      .filter { $0 != word && $0.first != "'" && !besides.contains($0) }
      .compactMap { candidate in real[candidate].map { (word: candidate, rank: $0) } }
      .sorted { $0.rank < $1.rank }
      .prefix(keep)
      .map(\.word)
  }

  /// Ways to read one typed run as two or three listed words: a missed Space,
  /// or a letter beside the space bar struck in its place.
  func splits(of typed: String, parts: Int = 3) -> [[String]] {
    func whole(_ word: Substring) -> Bool {
      (word.count > 1 || word == "a" || word == "i") && known.contains(String(word))
    }
    func readings(_ rest: Substring, left: Int) -> [[String]] {
      var found: [[String]] = whole(rest) ? [[String(rest)]] : []
      guard left > 1, rest.count > 1 else {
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
