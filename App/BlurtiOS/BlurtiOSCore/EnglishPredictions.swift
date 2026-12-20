import Foundation

/// English typing rules over UIKit's ranked spelling guesses and continuations.
enum EnglishPredictions {
  static let phrases = [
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
    "on my": "way first birthday", "on the": "way phone other", "see you": "in tomorrow soon",
    "thank you": "for so very", "how are": "you things we", "let me": "know see check",
    "i don’t": "know think want", "call you": "in when later", "to you": "later tomorrow soon",
    "are you": "going still sure", "do you": "want have know", "can you": "please send help",
    "you can": "do get see", "you are": "the a so", "you have": "a to any", "going to": "be the get",
    "have a": "great good nice", "a great": "day time weekend", "a good": "day time idea",
    "how much": "is do are", "in the": "morning afternoon evening", "at the": "end same moment",
    "meet you": "at in there", "help you": "with do if", "show you": "how the something",
    "tell you": "what that how", "join you": "for in later", "you and": "I me your",
    "do not": "know have want", "did not": "want know have", "will not": "be go come",
    "should not": "be have go", "don’t": "know have want", "didn’t": "want know have",
    "glad to": "see hear help", "nice to": "meet see have", "good to": "be see hear",
    "happy to": "help see be", "sorry to": "hear bother say", "pleased to": "meet see hear",
    "ready to": "go leave do", "able to": "do help get", "like to": "see go be",
    "lot of": "time people money", "one of": "the my those", "part of": "the a my", "upon a": "time new good",
    "as much": "as money time", "soon as": "possible I you", "long as": "you I it", "far as": "I the we",
    "well as": "the you I", "more and": "more then I", "up and": "down running ready",
    "back and": "forth I the", "now and": "then again I", "here and": "there now I",
    "day and": "night the I", "left and": "right the I", "good and": "bad evil the",
    "black and": "white blue red", "friends and": "family relatives neighbors", "mom and": "dad I my",
    "bread and": "butter milk cheese", "butter and": "jelly sugar cheese",
    "fish and": "chips meat vegetables", "salt and": "pepper vinegar spices",
  ]

  // These words can be literal after a subject or verb ("we were", "I feel ill").
  // At a clause boundary the contracted reading is more likely ("I think I'll").
  private static let clauseIntroducers: Set<String> = [
    "believe", "bet", "guess", "hope", "if", "imagine", "know", "maybe", "mean", "said", "say", "says",
    "suppose", "that", "think", "thought", "unless", "when", "whether",
  ]

  // A spelling guess for a short word needs more evidence than edit
  // distance. Keep likely initials and nearly finished words unchanged.
  private static let shortWords: Set<String> = [
    "am", "an", "as", "at", "be", "by", "do", "go", "he", "if", "in", "is", "it", "me", "my", "no", "of",
    "on", "or", "so", "to", "up", "us", "we", "and", "are", "but", "can", "for", "not", "the", "was", "you",
  ]

  static func startsClause(after prefix: String) -> Bool {
    guard let last = prefix.split(whereSeparator: \.isWhitespace).last else {
      return true
    }
    return last.last.map { ".!?".contains($0) } == true || clauseIntroducers.contains(last.lowercased())
  }

  /// Only consider a misspelled fragment at the end of a field. A single continuation
  /// or several forms of the same leading word are stronger than a list of alternatives.
  static func completion(_ word: String, after prefix: String, from choices: [String]) -> String? {
    let hasContext = prefix.contains(where: \.isLetter)
    guard word.count >= (hasContext ? 4 : 6), let first = choices.first,
      first.lowercased().hasPrefix(word), first.allSatisfy(\.isLetter),
      (2...5).contains(first.count - word.count)
    else {
      return nil
    }
    if choices.count == 1 {
      return first
    }
    let others = choices.dropFirst().prefix(3)
    if others.contains(first + "'s") || others.contains(first + "’s") || others.first == first + "ly" {
      return first
    }
    if let last = prefix.split(separator: " ").last,
      ["really", "so", "very", "quite", "too"].contains(last.lowercased()),
      others.contains(first + "ly")
    {
      return first
    }
    guard others.first?.hasPrefix(first) == true else {
      return nil
    }
    let variants = others.prefix(2)
    return variants.contains(first + "s") || variants.contains(first + "es") || variants.contains(first + "ing")
      ? first : nil
  }

  /// With room for only two continuations, use the last slot for a different
  /// stem or part of speech before showing a second form of the same word.
  static func diverseCompletions(_ choices: [String]) -> [String] {
    guard choices.count >= 3, choices[0].count >= 4, choices[1].hasPrefix(choices[0]) else {
      return choices
    }
    let ending = choices[1].dropFirst(choices[0].count)
    guard ["s", "es", "d", "ed", "ing", "ly", "ment"].contains(ending),
      !choices[2].contains(where: \.isWhitespace)
    else {
      return choices
    }
    var result = choices
    result.swapAt(1, 2)
    return result
  }

  static func nearbyCorrection(_ word: String, _ guess: String, completions: [String]) -> Bool {
    guard shortWords.contains(guess), word.count == guess.count,
      word.count == 3 || word.contains(where: { "aeiou".contains($0) }),
      !completions.prefix(3).contains(where: { $0.count == word.count + 1 && $0.lowercased().hasPrefix(word) })
    else {
      return false
    }
    return adjacentSubstitution(word, guess)
  }

  static func adjacentSubstitution(_ word: String, _ guess: String) -> Bool {
    guard word.count == guess.count else {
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
    let fallback = phrases[String(last)] ?? "the and I"
    if words.count == 2, let phrase = phrases[words.joined(separator: " ")] {
      return phrase.split(separator: " ").map(String.init)
    }
    if ["good", "thank", "happy", "hello", "i’m"].contains(String(last)) {
      return fallback.split(separator: " ").map(String.init)
    }
    var result = EnglishUsage.shared.candidates(after: prefix).prefix(3).map(EnglishUsage.display)
    for word in fallback.split(separator: " ").map(String.init) where result.count < 3 && !result.contains(word) {
      result.append(word)
    }
    return result
  }
}
