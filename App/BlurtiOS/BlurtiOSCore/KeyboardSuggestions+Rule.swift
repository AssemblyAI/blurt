import Foundation

extension KeyboardSuggestions {
  /// The correction rule's settings, chosen on the typing study's development
  /// fold (evals/keyboard-usage/training/piece_bench.py is the same rule in Python).
  /// Leads are in natural-log units of the model's probability.
  struct Rule {
    /// The lead another reading needs over a real word.
    var margin: Float = 7
    /// The lead it needs over a word on no list.
    var unlisted: Float = 1
    /// The lead the same letters with an apostrophe moved need ("ill", "I'll").
    var apostrophe: Float = -2
    /// The lead a real word read as several words needs, on the model's score without the letters.
    var split: Float = 4.5
    /// The least such score a word of a split may average: the words must read fluently.
    var fluent: Float = -5
    /// The most letter edits between a word and its replacement; one for a short word.
    var reach = 2
    /// For a word on no list, how many real words one edit away join the model's guesses.
    var look = 4
    /// The least probability a word needs to be offered on the bar.
    var show: Float = 0.5
  }

  /// What the rule makes of one typed word, in the model's lowercase spelling.
  struct Reading {
    /// What Space should put in the word's place, if anything.
    var correction: String?
    /// Every other word considered, likeliest first.
    var others: [NextPiece.Candidate]
    /// Whether the typed word is a real one.
    var listed: Bool
    /// The score a rewrite of this word and the one before must beat.
    var single: Float?

    init(of key: String, after before: [Int], among found: [NextPiece.Candidate], by model: NextPiece, rule: Rule) {
      listed = model.real[key] != nil
      others = found.filter { $0.word != key }
      if !listed, key.count > 2 {
        // The model rarely proposes an uncommon word, so the list does.
        others += model.neighbours(of: key, besides: Set(found.map(\.word)), keep: rule.look)
          .map { NextPiece.Candidate(word: $0, score: model.score(of: $0, after: before, typed: key)) }
        others.sort { $0.score > $1.score }
      }
      let reach = key.count > 4 ? rule.reach : min(rule.reach, 1)
      let best = others.first { NextPiece.edits(key, $0.word) <= reach }
      // A missed Space is judged on how the words read, so the model scores it without the letters.
      let whole = listed ? model.score(of: key, after: before, typed: "") + rule.split : -.infinity
      let apart = model.splits(of: key)
        .map { (words: $0, score: model.score(ofAll: $0, after: before, typed: false)) }
        .filter { $0.score >= rule.fluent * Float($0.words.count) && $0.score > whole }
        .max { $0.score < $1.score }
      let typed = model.score(of: key, after: before, typed: key)
      let floor = typed + (listed ? rule.margin : rule.unlisted)
      let bare = key.replacing("'", with: "")
      let marked = others.filter { $0.word.replacing("'", with: "") == bare }.max { $0.score < $1.score }
      single = listed ? floor : best?.score
      if let fixed = KeyboardSuggestions.contractions[key] {
        correction = fixed
      } else if let apart {
        correction = apart.words.joined(separator: " ")
      } else if let marked, marked.score > typed + rule.apostrophe {
        correction = marked.word
      } else if let best, best.score > floor {
        correction = best.word
      }
    }
  }

  /// Spellings that are another word missing its apostrophe and not words themselves.
  static let contractions = Dictionary(
    uniqueKeysWithValues:
      """
      i'm i've don't doesn't didn't isn't wasn't aren't weren't haven't hasn't hadn't can't won't couldn't \
      wouldn't shouldn't mustn't you're you've you'll they're they've they'll we've would've could've should've \
      that's what's there's here's where's who's he's she's ain't y'all o'clock
      """
      .split(separator: " ").map { (String($0.replacing("'", with: "")), String($0)) }
  )

  /// The pronoun is the one word the model spells in lowercase that is never written so.
  static func shown(_ word: String, for input: Input) -> String {
    input.formatted(word == "i" || word.hasPrefix("i'") ? "I" + word.dropFirst() : word)
  }
}
