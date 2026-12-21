import Foundation

/// Keep the feature order and scales in sync with the keyboard training notebook.
/// The vocabulary index gives a compact approximation of word frequency.
nonisolated struct EditFeatures {
  let tokens: [Int]
  private let text: String
  private let first: String
  private let statistics: [Float]

  init(_ word: String, ids: [String: Int]) {
    text = word.lowercased().replacingOccurrences(of: "’", with: "'")
    let words = text.split(separator: " ").prefix(3)
    first = words.first.map(String.init) ?? ""
    let ranks = words.map { ids[String($0)] ?? 0 }
    tokens = ranks + [Int](repeating: 0, count: 3 - ranks.count)
    let count = Float(max(1, words.count))
    let total = ranks.reduce(Float(0)) { $0 + log(Float($1 == 0 ? 60_000 : $1)) }
    statistics = [
      Float(text.count) / 8, count / 3, Float(ranks.count { $0 == 0 }) / count,
      Float(words.map(\.count).min() ?? 0) / 5, total / count / 8,
    ]
  }

  /// The training data measures distance between key centers in key widths.
  private static func neighbor(_ lhs: String, _ rhs: String) -> Bool {
    guard lhs.count == rhs.count else {
      return false
    }
    let changed = zip(lhs, rhs).filter(!=)
    guard changed.count == 1, let pair = changed.first, let a = position(pair.0), let b = position(pair.1) else {
      return false
    }
    return hypot(a.0 - b.0, a.1 - b.1) <= 1.32
  }

  private static func position(_ letter: Character) -> (Double, Double)? {
    for (row, keys) in ["qwertyuiop", "asdfghjkl", "zxcvbnm"].enumerated() {
      if let index = keys.firstIndex(of: letter) {
        return (Double(keys.distance(from: keys.startIndex, to: index)) + [0, 0.25, 0.75][row], Double(row))
      }
    }
    return nil
  }

  func compared(to other: Self, prediction: NextWordCPU.Prediction?, hasRight: Bool) -> [Float] {
    var values = [Float](repeating: 0, count: 6)
    // A misspelling has no score of its own. The proposed word's score still
    // says whether it fits the sentence, so it follows the other features.
    var proposed = [Float](repeating: 0, count: 3)
    if first != other.first, let right = prediction?.score(other.first) {
      proposed = [1, right / 8, right == 0 ? 1 : 0]
      if let left = prediction?.score(first) {
        values = [left / 8, right / 8, (right - left) / 5, 1, left == 0 ? 1 : 0, right == 0 ? 1 : 0]
      }
    }
    let indicators = [
      text.count == other.text.count, Self.neighbor(text, other.text),
      text.filter { $0 != " " } == other.text.filter { $0 != " " },
      text.first == other.text.first, text.last == other.text.last, hasRight,
    ]
    values.append(contentsOf: indicators.map { $0 ? 1 : 0 })
    values += statistics + other.statistics
    values.append(swapEvidence(other))
    return values + proposed + shape(of: other)
  }

  /// Which single edit, if any, turns the typed text into the proposal:
  /// one substitution, an extra letter, a missing letter or a transposition.
  /// The last value is the length of the changed span, up to four letters.
  private func shape(of other: Self) -> [Float] {
    let source = Array(text)
    let target = Array(other.text)
    let shorter = min(source.count, target.count)
    var prefix = 0
    while prefix < shorter, source[prefix] == target[prefix] {
      prefix += 1
    }
    var suffix = 0
    while suffix < shorter - prefix, source[source.count - 1 - suffix] == target[target.count - 1 - suffix] {
      suffix += 1
    }
    let typed = source[prefix..<(source.count - suffix)]
    let proposed = target[prefix..<(target.count - suffix)]
    let flags = [
      typed.count == 1 && proposed.count == 1, typed.count == 1 && proposed.isEmpty,
      typed.isEmpty && proposed.count == 1,
      typed.count == 2 && proposed.count == 2 && typed.reversed().elementsEqual(proposed),
    ]
    return flags.map { $0 ? 1 : 0 } + [Float(min(4, max(typed.count, proposed.count))) / 4]
  }

  /// The last channel is zero except for a single adjacent transposition.
  /// A signed log rank ratio distinguishes the two directions of the swap.
  private func swapEvidence(_ other: Self) -> Float {
    // Stay within the training pairs. Similar-frequency words can be
    // legitimate regional spellings, even if two letters exchange places.
    let commonRank = min(tokens[0], other.tokens[0])
    let rareRank = max(tokens[0], other.tokens[0])
    guard (1..<5_000).contains(commonRank), rareRank > max(250, 3 * commonRank),
      text.count >= 3, text.count == other.text.count, text.allSatisfy(\.isLetter),
      text == first, other.text == other.first
    else {
      return 0
    }
    let common = zip(text, other.text).prefix(while: ==).count
    let a = text.dropFirst(common)
    let b = other.text.dropFirst(common)
    guard a.count >= 2, a.prefix(2).reversed().elementsEqual(b.prefix(2)), a.dropFirst(2) == b.dropFirst(2) else {
      return 0
    }
    let ratio = log(Float(tokens[0]) / Float(other.tokens[0]))
    return min(1, max(-1, ratio / 8))
  }
}
