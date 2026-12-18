import Foundation

/// UITextChecker needs a nonempty partial word. Bridge the space before
/// the next key with common English continuations. Never auto-insert one.
enum EnglishPredictions {
  private static let phrases = [
    "i": "don’t have am", "i’m": "going not sure", "i’ll": "be let call", "i’ve": "been got never",
    "you": "can are have", "you’re": "welcome going the", "we": "can have are", "we’re": "going not all",
    "they": "are have were", "he": "was is has", "she": "was is has", "it": "was is will",
    "it’s": "a not the", "this": "is was morning", "that": "is was the", "that’s": "a great what",
    "my": "own way phone", "your": "time help day", "the": "same best first", "a": "lot few little",
    "to": "the be do", "for": "the a me", "of": "the my course", "in": "the a my", "on": "the my a",
    "at": "the home work", "from": "the my you", "with": "you the me", "and": "I the then",
    "if": "you I we", "but": "I it the", "so": "much I sorry", "is": "the a it", "are": "you the we",
    "was": "a the going", "will": "be have do", "would": "be like love", "could": "you be have",
    "can": "you I we", "do": "you not it", "did": "you I not", "have": "a to been", "has": "been a to",
    "what": "is are do", "when": "you I are", "where": "are is did", "why": "not are do", "how": "are much do",
    "want": "to a you", "need": "to a help", "going": "to back home", "go": "to back ahead",
    "let": "me us you", "know": "if what that", "call": "me you back", "love": "you it this",
    "see": "you if the", "talk": "to about soon", "get": "a the to", "be": "there able a",
    "good": "morning luck afternoon", "happy": "birthday to new", "thank": "you goodness",
    "thanks": "for again so", "sorry": "for about I", "hello": "there everyone I", "hey": "there how I",
    "i was": "just thinking going", "i am": "going not sure", "i have": "a to been", "i love": "you it this",
    "on my": "way first birthday", "on the": "way phone other", "see you": "in tomorrow at",
    "thank you": "for so very", "how are": "you things we", "let me": "know see check",
    "i don’t": "know think want", "call you": "in when later", "to you": "later tomorrow soon",
    "are you": "going still sure", "do you": "want have know", "can you": "please send help",
    "you can": "do get see", "you are": "the a so", "you have": "a to any", "going to": "be the get",
    "have a": "great good nice", "a great": "day time weekend", "a good": "day time idea",
    "how much": "is do are", "in the": "morning afternoon evening", "at the": "end same moment",
  ]

  // A spelling guess for a short word needs more evidence than edit
  // distance. Keep likely initials and nearly finished words unchanged.
  private static let shortWords: Set<String> = [
    "am", "an", "as", "at", "be", "by", "do", "go", "he", "if", "in", "is", "it", "me", "my", "no", "of",
    "on", "or", "so", "to", "up", "us", "we", "and", "are", "but", "can", "for", "not", "the", "was", "you",
  ]

  static func nearbyCorrection(_ word: String, _ guess: String, completions: [String]) -> Bool {
    guard shortWords.contains(guess), word.count == guess.count,
      word.count == 3 || word.contains(where: { "aeiou".contains($0) }),
      !completions.prefix(3).contains(where: { $0.count == word.count + 1 && $0.lowercased().hasPrefix(word) })
    else {
      return false
    }
    let differences = zip(word, guess).filter(!=)
    guard differences.count == 1, let (from, to) = differences.first,
      let start = keyPosition(from), let end = keyPosition(to)
    else {
      return false
    }
    return abs(start.row - end.row) <= 1 && abs(start.column - end.column) <= 1
  }

  private static func keyPosition(_ letter: Character) -> (row: Int, column: Double)? {
    let rows = ["qwertyuiop", "asdfghjkl", "zxcvbnm"]
    for (row, keys) in rows.enumerated() {
      if let index = keys.firstIndex(of: letter) {
        let inset = [0.0, 0.5, 1.5][row]
        return (row, Double(keys.distance(from: keys.startIndex, to: index)) + inset)
      }
    }
    return nil
  }

  static func after(_ prefix: String) -> [String] {
    let words = prefix.lowercased().replacingOccurrences(of: "'", with: "’").split(separator: " ").suffix(2)
    guard let last = words.last else {
      return []
    }
    if last.last.map({ ".!?".contains($0) }) == true {
      return ["I", "The", "I’m"]
    }
    guard last.allSatisfy({ $0.isLetter || $0 == "’" }) else {
      return []
    }
    let options = phrases[words.joined(separator: " ")] ?? phrases[String(last)] ?? "the and I"
    return options.split(separator: " ").map(String.init)
  }
}
