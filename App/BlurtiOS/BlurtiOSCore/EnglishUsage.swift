import Foundation

/// Counts and ranked continuations compiled from the English training split in
/// evals/keyboard-usage. Never updated with text from the user. Index the
/// bundled rows once and only unpack the two matching rows per word.
nonisolated struct EnglishUsage: Sendable {
  static let shared = Self()

  private(set) var frequency: [String: Int] = [:]
  private var words = ["@"]
  private var ids = ["@": "0"]
  private var continuations: [String: String] = [:]

  private init() {
    guard let url = Bundle.main.url(forResource: "EnglishUsage", withExtension: "txt"),
      let data = try? Data(contentsOf: url)
    else { return }
    // All delimiters are ASCII. Scan bytes instead of walking nearly half a
    // million Characters before the keyboard can offer its first prediction.
    for line in Array(data).split(separator: UInt8(ascii: "\n")) where line.first != UInt8(ascii: "#") {
      if let tab = line.firstIndex(of: UInt8(ascii: "\t")) {
        guard let context = String(validating: line[..<tab], as: UTF8.self) else { continue }
        continuations[context] = String(validating: line[(tab + 1)...], as: UTF8.self)
      } else if let space = line.firstIndex(of: UInt8(ascii: " ")) {
        guard let display = String(validating: line[..<space], as: UTF8.self),
          let weight = String(validating: line[(space + 1)...], as: UTF8.self)
        else { continue }
        let word = display.lowercased()
        frequency[word] = Int(weight)
        ids[word] = String(words.count)
        words.append(display)
      }
    }
  }

  func display(_ key: String) -> String {
    guard let id = ids[key], let index = Int(id) else {
      return key
    }
    return words[index]
  }

  /// A capitalized word outside the vocabulary can fill the name position
  /// in a phrase without keeping a dictionary of people's names.
  func candidates(after prefix: String) -> [String] {
    let context = prefix.replacingOccurrences(of: "’", with: "'").split(separator: " ").suffix(2).map { token in
      let key = token.lowercased()
      return ids[key] ?? (token.first?.isUppercase == true ? "0" : "")
    }
    guard let last = context.last else {
      return []
    }
    let pair = context.count == 2 ? continuations[context.joined(separator: " ")] : nil
    let specific = pair?.split(separator: " ") ?? []
    let general = continuations[last]?.split(separator: " ") ?? []
    let ranked = specific + general.filter { !specific.contains($0) }
    return ranked.compactMap { token in
      guard let index = Int(token), words.indices.contains(index) else {
        return nil
      }
      return words[index].lowercased()
    }
  }

  /// UIKit completes a partial word. At an empty prefix the next word
  /// comes exclusively from observed continuations in the training split.
  func nextWords(after prefix: String) -> [String] {
    candidates(after: prefix).prefix(3).map(display)
  }

  /// Preserve short prefixes of common words, including a two-letter fragment
  /// that could also be somebody's initials.
  func isFragment(_ key: String, after prefix: String, first: String?) -> Bool {
    guard let next = first?.lowercased(), next.hasPrefix(key), next.count > key.count,
      key.count <= 5, !key.contains("'")
    else {
      return false
    }
    return key.count >= 4 || next.count == key.count + 1 || frequency[next, default: 0] >= 45
      || (key.count == 2 && !key.contains { "aeiou".contains($0) })
      || nextWords(after: prefix).contains { $0.lowercased().hasPrefix(key) }
  }

  /// Two common words typed without a space, or a bottom-row key hit
  /// instead of Space. Only split an unrecognized token.
  func split(_ letters: [Character]) -> String? {
    guard letters.count >= 5 else {
      return nil
    }
    for index in 1..<letters.count {
      let left = String(letters[..<index])
      guard let first = frequency[left] else { continue }
      if letters.count >= 7, index >= 2, "vb".contains(letters[index]) {
        let right = String(letters[(index + 1)...])
        if let second = frequency[right], first + second >= 83, min(first, second) >= 26 {
          return left + " " + right
        }
      }
      let right = String(letters[index...])
      guard let second = frequency[right] else { continue }
      let commonPair = candidates(after: left).contains(right)
      let commonInitial = left.count == 1 && first >= 60 && second >= 36
      let joined = min(left.count, right.count) > 1 && letters.count >= 7 && first + second >= 88
      if commonPair || commonInitial || joined || (left.count >= 5 && right.count >= 5) {
        return left + " " + right
      }
    }
    return nil
  }

  /// Compare a pair or triple without expanding two rows of candidate strings.
  func rank(_ word: String, after previous: String, precededBy earlier: String? = nil) -> Int? {
    guard let target = ids[word], let last = ids[previous] else {
      return nil
    }
    let key: String
    if let earlier {
      guard let first = ids[earlier] else {
        return nil
      }
      key = first + " " + last
    } else {
      key = last
    }
    return continuations[key]?.split(separator: " ").firstIndex(of: Substring(target))
  }
}
