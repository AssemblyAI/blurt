import Foundation

/// Counts and ranked continuations compiled from the English training split in
/// evals/keyboard-usage. Never updated with text from the user. Keep each row
/// as a slice of the resource and only unpack the two matching rows per word.
struct EnglishUsage {
  static let shared = Self()

  private(set) var frequency: [String: Int] = [:]
  private var words = ["@"]
  private var ids = ["@": "0"]
  private var continuations: [String: Substring] = [:]

  private init() {
    guard let url = Bundle.main.url(forResource: "EnglishUsage", withExtension: "txt"),
      let text = try? String(contentsOf: url, encoding: .utf8)
    else { return }
    for line in text.split(separator: "\n") where line.first != "#" {
      if let tab = line.firstIndex(of: "\t") {
        continuations[String(line[..<tab])] = line[line.index(after: tab)...]
      } else if let space = line.firstIndex(of: " ") {
        let word = String(line[..<space])
        frequency[word] = Int(line[line.index(after: space)...])
        ids[word] = String(words.count)
        words.append(word)
      }
    }
  }

  /// Only retain possible completions for this edit. No document history survives a reset.
  static func recentWords(before prior: Substring, matching word: String) -> [String] {
    guard let first = word.first?.lowercased() else {
      return []
    }
    let window: Substring = prior.suffix(192)
    return window.split(separator: " ")
      .filter { token in
        token.count >= 4 && token.first?.lowercased() == first && token.allSatisfy(\.isLetter)
      }
      .map { String($0) }
  }

  static func display(_ key: String) -> String {
    key == "i" || key.hasPrefix("i'") ? "I" + key.dropFirst() : key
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
      return words[index]
    }
  }

  func completions(_ word: String, after prefix: String) -> [String] {
    guard !prefix.isEmpty, word.count <= 4 else {
      return []
    }
    let key = word.lowercased().replacingOccurrences(of: "’", with: "'")
    // An established phrase needs one slot. Leave the other to UIKit.
    let pair = prefix.lowercased().replacingOccurrences(of: "’", with: "'").split(separator: " ").suffix(2)
    if pair.count == 2, let phrase = EnglishPredictions.phrases[pair.joined(separator: " ")],
      let ending = phrase.split(separator: " ").first(where: { $0.hasPrefix(key) && $0 != key })
    {
      return [String(ending)]
    }
    return candidates(after: prefix).filter { $0 != key && $0.hasPrefix(key) }.map(Self.display)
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
      || EnglishPredictions.after(prefix).contains { $0.lowercased().hasPrefix(key) }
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
      let article = left == "a" && second >= 36
      let joined = min(left.count, right.count) > 1 && letters.count >= 7 && first + second >= 88
      if commonPair || article || joined || (left.count >= 5 && right.count >= 5) {
        return left + " " + right
      }
    }
    return nil
  }
}
