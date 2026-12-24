// mutate-not-target: thresholds tuned on the typing study over model scores; AuriBenchmarkTests judges them.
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
    /// The most letter edits between a word and its replacement; one for a short word.
    var reach = 2
    /// For a word on no list, how many real words one edit away join the model's guesses.
    var look = 4
    /// The least probability a word needs to be offered on the bar; none, so the bar fills as Apple's does.
    var show: Float = 0
    /// The lead a neighbour of the word before needs once this word is typed; nil never looks back.
    var back: Float? = 1.5
    /// That lead for a word of three letters or fewer, which has many neighbours.
    var short: Float = 2.5
    /// How many of that word's commonest neighbours are tried.
    var tried = 6
    /// The slips a thumb makes, weighed with the model's reading; nil judges by the model alone.
    var channel: TypingChannel? = TypingChannel(spread: 0.5, twin: 0.05, vowel: 0.02)
    /// The share of the model's score read with the typed letters; the rest is read without them.
    var mix: Float = 0.5
    /// With the slips weighed, the lead another reading needs over a real word.
    var gate: Float = 3
    /// And the lead it needs over a word on no list.
    var stranger: Float = 0.5
    /// The lead over a long word on no list that is one slip from a real word: seldom a new word.
    var lax: Float = -2
    /// How many letters make such a word long.
    var long = 7
    /// From this many letters, two slips from a real word still count ("tommorow").
    var longer = 8
    /// How many words the slips alone put forward.
    var meant = 6
    /// A listed word this many times rarer than the reading it is a slip from is not trusted
    /// as a real word: the list is counted from text that repeats common misspellings.
    var doubt: Float? = 5
    /// Only a listed word past this place in the list is doubted; a commoner one is a word.
    var rare = 25_000
  }

  /// What the rule makes of one typed word, in the model's lowercase spelling.
  nonisolated struct Reading {
    /// A typed word as the rule has read it so far.
    private struct Heard {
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
    private var others: [NextPiece.Candidate]
    /// Whether the typed word is a real one.
    var listed: Bool
    /// The score a rewrite of this word and the one before must beat.
    var single: Float?

    init(of key: String, after before: [Int], among found: [NextPiece.Candidate], by model: NextPiece, rule: Rule) {
      listed = model.real[key] != nil
      others = found.filter { $0.word != key }
      // The ranked list and the thumb-slip model use the same one-edit search.
      let neighbours = key.count > 1 ? model.neighbours(of: key) : []
      if !listed, key.count > 2 {
        // The model rarely proposes an uncommon word, so the list does.
        let predicted = Set(found.map(\.word))
        others +=
          neighbours
          .filter { !predicted.contains($0) }
          .prefix(rule.look)
          .map { NextPiece.Candidate(word: $0, score: model.score(of: $0, after: before, typed: key)) }
        others.sort { $0.score > $1.score }
      }
      let reach = key.count > 4 ? rule.reach : min(rule.reach, 1)
      var best = others.first { NextPiece.edits(key, $0.word) <= reach }
      if let fixed = KeyboardSuggestions.contractions[key] {
        single = listed ? model.score(of: key, after: before, typed: key) + rule.margin : best?.score
        correction = fixed
        return
      }
      // A missed Space is judged on how the words read, so the model scores it without the letters.
      let apart = Self.bestSplit(of: key, after: before, listed: listed, by: model, rule: rule)
      let typed = model.score(of: key, after: before, typed: key)
      var floor = typed + (listed ? rule.margin : rule.unlisted)
      let bare = key.replacing("'", with: "")
      var marked = Self.markedContraction(for: key, bare: bare, after: before, among: others, by: model)
      single = listed ? floor : best?.score
      if let channel = rule.channel, key.count > 1, !Task.isCancelled {
        let heard = Heard(key: key, typed: typed, before: before, reach: reach, listed: listed, neighbours: neighbours)
        best = Self.weighed(heard, among: others, by: model, through: channel, rule: rule)
        floor = -.infinity
        if let alternative = marked,
          !alternative.word.contains("'")
            || model.score(of: alternative.word, after: before, typed: "")
              < model.score(of: key, after: before, typed: "")
        {
          marked = nil
        }
      }
      if let apart {
        correction = apart.words.joined(separator: " ")
      } else if let marked, marked.score > typed + (rule.channel == nil ? rule.apostrophe : -3.5) {
        correction = marked.word
      } else if let best, best.score > floor, !Self.isFragment(key, best: best.word, prediction: found.first?.word) {
        correction = best.word
      }
    }

    private static func markedContraction(
      for key: String, bare: String, after before: [Int], among others: [NextPiece.Candidate], by model: NextPiece
    ) -> NextPiece.Candidate? {
      if let existing = others.filter({ $0.word.replacing("'", with: "") == bare }).max(by: { $0.score < $1.score }) {
        return existing
      }
      guard
        let candidate = NextPiece.confusions[key]?.first(where: { word in
          word.contains("'") && word.replacing("'", with: "") == bare
        })
      else {
        return nil
      }
      return NextPiece.Candidate(word: candidate, score: model.score(of: candidate, after: before, typed: key))
    }

    private static func bestSplit(
      of key: String, after before: [Int], listed: Bool, by model: NextPiece, rule: Rule
    ) -> (words: [String], score: Float)? {
      let candidates = model.splits(of: key)
      guard !candidates.isEmpty else {
        return nil
      }
      let place = model.real[key] ?? 0
      let splitLead = place >= rule.rare ? rule.split / 2 : rule.split
      let whole = listed ? model.score(of: key, after: before, typed: "") + splitLead : -.infinity
      let floorPerWord = listed ? rule.fluent : rule.fluent - 0.5
      return
        candidates
        .map { (words: $0, score: model.score(ofAll: $0, after: before, typed: false)) }
        .filter { $0.score >= floorPerWord * Float($0.words.count) && $0.score > whole }
        .max { $0.score < $1.score }
    }

    /// A short prefix is often one edit from a different word. Offer the
    /// completion for a tap instead of turning “hel” into “hell” on Space.
    private static func isFragment(_ key: String, best: String, prediction: String?) -> Bool {
      guard key.count <= 4, !best.contains("'") else {
        return false
      }
      return best.hasPrefix(key) || (prediction != key && prediction?.hasPrefix(key) == true)
    }

    /// The reading that beats the typed word once the slips and the model's reading of the
    /// sentence are weighed together, if one does.
    private static func weighed(
      _ heard: Heard,
      among others: [NextPiece.Candidate],
      by model: NextPiece,
      through channel: TypingChannel,
      rule: Rule
    ) -> NextPiece.Candidate? {
      let key = heard.key
      func plain(_ word: String) -> Float { model.score(of: word, after: heard.before, typed: "") }
      func total(_ word: String, read hinted: Float) -> Float {
        channel.score(of: key, meaning: word) + rule.mix * hinted + (1 - rule.mix) * plain(word)
      }
      var meant = Set(model.meant(by: key, among: heard.neighbours, through: channel, keep: rule.meant))
      meant.formUnion(NextPiece.confusions[key] ?? [])
      meant.subtract(others.map(\.word) + [key])
      let more = meant.map { word in
        NextPiece.Candidate(word: word, score: model.score(of: word, after: heard.before, typed: key))
      }
      // A reading more slips away than a correction may be is no candidate.
      let top = (others + more)
        .filter { NextPiece.edits(key, $0.word) <= heard.reach }
        .map { NextPiece.Candidate(word: $0.word, score: total($0.word, read: $0.score)) }
        .max { ($0.score, $0.word) < ($1.score, $1.word) }
      let slips = key.count >= rule.longer ? 2 : 1
      let slip = key.count >= rule.long && top.map { NextPiece.edits(key, $0.word) <= slips } == true
      let own = total(key, read: heard.typed)
      let place = model.real[key] ?? 0
      let doubted =
        place >= rule.rare
        && rule.doubt.map { Float(place) >= $0 * Float((top.flatMap { model.real[$0.word] } ?? 0) + 1) } == true
      let stays = own + (heard.listed && !doubted ? rule.gate : slip ? rule.lax : rule.stranger)
      return top.flatMap { $0.score > stays ? $0 : nil }
    }

    /// Complete the letters on screen or the highlighted spelling (e.g.
    /// “wiht”, “with”, “without”). Skip distant guesses for unfamiliar text.
    func alternatives(for key: String, least: Float) -> [String] {
      let contraction = NextPiece.confusions[key]?.first { $0.contains("'") && $0.replacing("'", with: "") == key }
      var completions = [contraction].compactMap(\.self)
      var nearby: [String] = []
      for candidate in others where candidate.score >= least {
        let word = candidate.word
        if word.hasPrefix(key) || correction.map(word.hasPrefix) == true {
          completions.append(word)
        } else if NextPiece.edits(key, word) <= (key.count <= 4 ? 1 : 2) {
          nearby.append(word)
        }
      }
      return completions + nearby
    }
  }

  /// Spellings that are another word missing its apostrophe and not words themselves.
  nonisolated static let contractions = Dictionary(
    uniqueKeysWithValues:
      """
      i'm i've don't doesn't didn't isn't wasn't aren't weren't haven't hasn't hadn't can't won't couldn't \
      wouldn't shouldn't mustn't needn't shan't you're you've you'll you'd they're they've they'll they'd \
      we've would've could've should've might've must've that's what's there's here's where's who's how's why's \
      he's she's it'll that'll who'll there'll it'd that'd who'd where'd how'd there'd what've who've \
      ain't y'all o'clock ma'am
      """
      .split(separator: " ").map { (String($0.replacing("'", with: "")), String($0)) }
  )

  /// The pronoun is the one word the model spells in lowercase that is never written so.
  nonisolated static func shown(_ word: String, for input: Input) -> String {
    input.formatted(word == "i" || word.hasPrefix("i'") ? "I" + word.dropFirst() : word)
  }
}
