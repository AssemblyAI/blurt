// mutate-not-target: thresholds tuned on the typing study over model scores; AuriBenchmarkTests judges them.
import Foundation

extension KeyboardSuggestions {
  /// The correction rule's settings, chosen on the typing study's development
  /// fold (evals/keyboard-usage/training/piece_bench.py is the same rule in Python).
  /// Leads are in natural-log units of the model's probability.
  nonisolated struct Rule {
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
    /// The lead two words with a slip in one need over every one-word reading; nil never tries them.
    var loose: Float? = 4
    /// The least the model's score without the letters may average over those two words.
    var looseFluent: Float = -7
    /// The most letter edits between a word and its replacement; one for a short word.
    var reach = 2
    /// For a word on no list, how many real words one edit away join the model's guesses.
    var look = 4
    /// The least probability a word needs to be offered on the bar; none, so the bar fills as Apple's does.
    var show: Float = 0
    /// The lead a neighbour of the word before needs once this word is typed; nil never looks back.
    var back: Float? = 0.5
    /// That lead for a word of three letters or fewer, which has many neighbours.
    var short: Float = 1.6
    /// That lead for an explicit real-word confusion pair ("to"/"too", "in"/"on", "there"/"their").
    var backConfusion: Float = 2
    /// That lead for an apostrophe-only look-back ("ill" -> "I'll", "its" -> "it's", "it's" -> "its").
    var backApostrophe: Float = -1
    /// Weights used when re-scoring the previous word with right-hand context.
    var backChannelWeight: Float = 0.7
    var backHintWeight: Float = 0.8
    var backPlainWeight: Float = 0.5
    /// How many of that word's commonest neighbours are tried.
    var tried = 6
    /// The slips a thumb makes, weighed with the model's reading; nil judges by the model alone.
    var channel: TypingChannel? = TypingChannel(
      spread: 0.5, twin: 0.03, vowel: 0.02, vowelSwap: 0.08, empiricalBlend: 0.4
    )
    /// The share of the model's score read with the typed letters for prefix completions.
    var mix: Float = 0.5
    /// Separate weights on hinted and plain model log-probabilities in `weighed`.
    var hintWeight: Float = 0.45
    var plainWeight: Float = 0.35
    /// With the slips weighed, the lead another reading needs over a real word.
    var gate: Float = 1
    /// That lead for a real word of three letters or fewer.
    var gateShort: Float = 1.5
    /// And the lead it needs over a word on no list.
    var stranger: Float = -0.4
    /// That lead for a short unlisted word (<= 4 letters), protecting names and short abbreviations.
    var strangerShort: Float = -0.3
    /// The lead over a long word on no list that is one slip from a real word: seldom a new word.
    var lax: Float = -4.5
    /// How many letters make such a word long.
    var long = 7
    /// From this many letters, two slips from a real word still count ("tommorow").
    var longer = 8
    /// How many words the slips alone put forward.
    var meant = 6
    /// A listed word this many times rarer than the reading it is a slip from is not trusted
    /// as a real word: the list is counted from text that repeats common misspellings.
    var doubt: Float? = 2.5
    /// Only a listed word past this place in the list is doubted; a commoner one is a word.
    var rare = 20_000
    /// Weak preference for commoner words via `-rankPrior * log(rank + 2)`.
    var rankPrior: Float = 0.1
    /// Margin adjustment for 2-edit candidates on unlisted words (negative relaxes).
    var unlistedEdit2: Float = 0
    /// Extra penalty when mutating the first letter of a listed word.
    var firstDiffPenalty: Float = 0.2
    /// Maximum stem rank for regular English inflections ("faxing", "biked") to count as real.
    var inflectRank = 0
    /// Stricter leads for mid-sentence capitalized words (OOV and doubted rare), keeping proper names safe.
    var nameGate: Float = 0.2
    var nameLax: Float = -3.4
    var nameRareGate: Float = 2.0
    /// Minimum plain LM fluency required before rewriting a short (<= 6 char) capitalized name ("i met Doign").
    var nameFluent: Float = -13.5
  }

  /// What the rule makes of one typed word, in the model's lowercase spelling.
  nonisolated struct Reading {
    /// A typed word as the rule has read it so far.
    struct Heard {
      let key: String
      /// The model's score for the word as typed, read with its letters.
      let typed: Float
      let before: [Int]
      /// The most slips a correction may be from it.
      let reach: Int
      let listed: Bool
      let neighbours: [String]
    }

    /// What Space should put in the word's place, if anything.
    var correction: String?
    /// Every other word considered, likeliest first.
    var others: [NextPiece.Candidate]
    /// Prefix completions from the trie and depth-0 logits, likeliest first.
    var prefixes: [NextPiece.Candidate]
    /// Whether the typed word is a real one.
    var listed: Bool

    init(
      of key: String,
      after before: [Int],
      among found: [NextPiece.Candidate],
      by model: NextPiece,
      rule: Rule,
      isName: Bool = false
    ) {
      listed = model.real[key] != nil
      let neighbours = key.count > 1 ? model.neighbours(of: key) : []
      let reach = (key.count > 4 || (key.count == 4 && !listed)) ? rule.reach : min(rule.reach, 1)
      let typed = model.score(of: key, after: before, typed: key)
      let heard = Heard(key: key, typed: typed, before: before, reach: reach, listed: listed, neighbours: neighbours)
      others = Self.expandedOthers(from: found, heard: heard, by: model, rule: rule)
      prefixes = model.prefixCompletions(after: before, typed: key, beam: others, keep: 6, mix: rule.mix)
      var floor = typed + (listed ? rule.margin : rule.unlisted)
      var best = others.first { NextPiece.edits(key, $0.word) <= reach }
      let apart = isName ? [] : Self.bestSplit(of: key, listed: listed, after: before, by: model, rule: rule)
      let loose = isName || !apart.isEmpty ? [] : Self.looseSplit(heard, among: others, by: model, rule: rule)
      var marked = isName ? nil : Self.bestMarked(of: key, among: others, after: before, by: model)
      if let channel = rule.channel, key.count > 1, !Task.isCancelled {
        best = Self.weighed(heard, among: others, by: model, through: channel, rule: rule, isName: isName)
        floor = -.infinity
        marked = Self.verifiedMarked(marked, key: key, after: before, by: model)
      }
      let decision = Decision(
        heard: heard,
        isName: isName,
        apart: apart.isEmpty ? loose : apart,
        marked: marked,
        best: best,
        floor: floor,
        prediction: found.first?.word
      )
      correction = Self.pickCorrection(decision, by: model, rule: rule)
    }

    /// Complete the letters on screen or the highlighted spelling (e.g.
    /// “wiht”, “with”, “within”). Skip distant guesses for unfamiliar text.
    func alternatives(for key: String, least: Float) -> [String] {
      let contraction = NextPiece.confusions[key]?.first { $0.contains("'") && $0.replacing("'", with: "") == key }
      var completions = [contraction].compactMap(\.self)
      var nearby: [String] = []
      for candidate in others where candidate.score >= least {
        let word = candidate.word
        if word.hasPrefix(key) || correction.map(word.hasPrefix) == true {
          if !completions.contains(word) { completions.append(word) }
        } else if NextPiece.edits(key, word) <= (key.count <= 4 ? 1 : 2) {
          nearby.append(word)
        }
      }
      for candidate in prefixes where candidate.score >= least && !completions.contains(candidate.word) {
        completions.append(candidate.word)
      }
      return completions + nearby
    }
  }

  /// Spellings that are another word missing its apostrophe and not words themselves.
  nonisolated static let contractions = Dictionary(
    uniqueKeysWithValues:
      """
      i'm i've don't doesn't didn't isn't wasn't aren't weren't haven't hasn't hadn't can't won't couldn't \
      wouldn't shouldn't mustn't needn't shan't you're you've you'll you'd they're they've they'll they'd we've \
      would've could've should've must've might've that's what's there's here's where's who's he's she's how's \
      when's why's it'll that'll there'll who'll who've who'd what'll what've what'd where'd how'd that'd there'd \
      it'd ain't y'all o'clock ma'am
      """
      .split(separator: " ").map { (String($0.replacing("'", with: "")), String($0)) }
  )

  /// The pronoun is the one word the model spells in lowercase that is never written so.
  nonisolated static func shown(_ word: String, for input: Input) -> String {
    input.formatted(word == "i" || word.hasPrefix("i'") ? "I" + word.dropFirst() : word)
  }
}
