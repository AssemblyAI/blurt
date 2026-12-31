// mutate-not-target: thresholds tuned on the typing study over model scores; AuriBenchmarkTests judges them.
import Foundation

extension KeyboardSuggestions {
  nonisolated struct ReadingDecision {
    let heard: Reading.Heard
    let isName: Bool
    let apart: [String]
    let marked: NextPiece.Candidate?
    let best: NextPiece.Candidate?
    let floor: Float
    let prediction: NextPiece.Candidate?
  }
}

nonisolated extension KeyboardSuggestions.Reading {
  typealias Decision = KeyboardSuggestions.ReadingDecision

  private struct Context {
    let heard: Heard
    let model: NextPiece
    let channel: TypingChannel
    let rule: KeyboardSuggestions.Rule
    let isName: Bool
    let isReal: Bool
    let inflected: Bool
    let place: Int
    let maxRank: Int
    let own: Float
  }

  static func expandedOthers(
    from found: [NextPiece.Candidate],
    heard: Heard,
    by model: NextPiece,
    rule: KeyboardSuggestions.Rule
  ) -> [NextPiece.Candidate] {
    var list = found.filter { $0.word != heard.key }
    guard !heard.listed, heard.key.count > 2, KeyboardSuggestions.contractions[heard.key] == nil else {
      return list
    }
    let predicted = Set(found.map(\.word))
    list += heard.neighbours
      .filter { !predicted.contains($0) }
      .prefix(rule.look)
      .map { NextPiece.Candidate(word: $0, score: model.score(of: $0, after: heard.before, typed: heard.key)) }
    list.sort { $0.score > $1.score }
    return list
  }

  static func bestSplit(
    of key: String, listed: Bool, after before: [Int], by model: NextPiece, rule: KeyboardSuggestions.Rule
  ) -> [String] {
    let place = model.real[key] ?? 0
    let splitLead = (place >= rule.rare || !model.known.contains(key)) ? rule.split / 2 : rule.split
    let whole = listed ? model.score(of: key, after: before, typed: "") + splitLead : -.infinity
    let floorPerWord = listed ? rule.fluent : rule.fluent - 0.5
    return model.splits(of: key)
      .map { (words: $0, score: model.score(ofAll: $0, after: before, typed: false)) }
      .filter { $0.score >= floorPerWord * Float($0.words.count) && $0.score > whole }
      .max { $0.score < $1.score }?.words ?? []
  }

  static func bestMarked(
    of key: String, among others: [NextPiece.Candidate], after before: [Int], by model: NextPiece
  ) -> NextPiece.Candidate? {
    let bare = key.replacing("'", with: "")
    if let hit = others.filter({ $0.word.replacing("'", with: "") == bare }).max(by: { $0.score < $1.score }) {
      return hit
    }
    guard let confused = NextPiece.confusions[key]?.first(where: { $0.replacing("'", with: "") == bare }) else {
      return nil
    }
    return NextPiece.Candidate(word: confused, score: model.score(of: confused, after: before, typed: key))
  }

  static func verifiedMarked(
    _ marked: NextPiece.Candidate?, key: String, after before: [Int], by model: NextPiece, listedMargin: Float = 0.8
  ) -> NextPiece.Candidate? {
    guard let alternative = marked else {
      return nil
    }
    let margin: Float = (model.real[key] ?? .max) < 5_000 ? listedMargin : 0
    guard alternative.word.contains("'"),
      model.score(of: alternative.word, after: before, typed: "")
        >= model.score(of: key, after: before, typed: "") + margin
    else {
      return nil
    }
    return alternative
  }

  static func pickCorrection(
    _ decision: Decision, by model: NextPiece, rule: KeyboardSuggestions.Rule
  ) -> String? {
    let key = decision.heard.key
    if !decision.isName, let fixed = KeyboardSuggestions.contractions[key] {
      if key == "im",
        model.score(of: "in", after: decision.heard.before, typed: "")
          > model.score(of: "i'm", after: decision.heard.before, typed: "") + 2.0
      {
        return "in"
      }
      return fixed
    }
    if !decision.apart.isEmpty {
      return decision.apart.joined(separator: " ")
    }
    if let marked = decision.marked,
      marked.score > decision.heard.typed + (rule.channel == nil ? rule.apostrophe : rule.markLead)
    {
      return marked.word
    }
    if let best = decision.best, best.score > decision.floor,
      !isFragment(key, best: best.word, prediction: decision.prediction, isKnown: model.known.contains(key))
    {
      return best.word
    }
    return nil
  }

  /// A short prefix is often one edit from a different word. Offer the
  /// completion for a tap instead of turning “hel” into “hell” (or “devel” into “devil”) on Space.
  static func isFragment(
    _ key: String, best: String, prediction: NextPiece.Candidate?, isKnown: Bool
  ) -> Bool {
    guard !best.contains("'"), !isKnown else {
      return false
    }
    if key.count <= 4, best.hasPrefix(key) {
      return true
    }
    guard key.count <= 5, let prediction, prediction.word != key, prediction.word.hasPrefix(key) else {
      return false
    }
    return prediction.score >= -1.0
  }

  private static func inflectionStems(for word: String) -> (stems: [String], suffix: String)? {
    if word.hasSuffix("ing"), word.count >= 6 {
      return (doublingStems(String(word.dropLast(3))), "ing")
    }
    if word.hasSuffix("ed"), word.count >= 5 {
      let base = String(word.dropLast(2))
      var stems = doublingStems(base)
      if base.hasSuffix("i"), base.count >= 3 { stems.append(String(base.dropLast()) + "y") }
      return (stems, "ed")
    }
    if word.hasSuffix("ies"), word.count >= 5 {
      return ([String(word.dropLast(3)) + "y"], "ies")
    }
    if word.hasSuffix("es"), word.count >= 5 {
      return ([String(word.dropLast(2)), String(word.dropLast(1))], "es")
    }
    if word.hasSuffix("s"), !word.hasSuffix("ss"), word.count >= 5 {
      return ([String(word.dropLast(1))], "s")
    }
    if word.hasSuffix("ly"), word.count >= 5 {
      let base = String(word.dropLast(2))
      return (base.hasSuffix("i") ? [base, String(base.dropLast()) + "y"] : [base], "ly")
    }
    return nil
  }

  private static func doublingStems(_ base: String) -> [String] {
    var stems = [base, base + "e"]
    if base.count >= 3, let last = base.last, base.dropLast().last == last {
      stems.append(String(base.dropLast()))
    }
    return stems
  }

  /// Whether `word` is a regular English inflection of a common listed stem
  /// (protects valid words missing from the web list like "faxing" or "biked",
  /// while rejecting consonant-doubling errors like "occured", "begining", "comming").
  static func isInflectedReal(_ word: String, by model: NextPiece, maxRank: Int) -> Bool {
    guard maxRank > 0, word.count >= 5, !word.contains("'"),
      let parsed = inflectionStems(for: word),
      parsed.stems.contains(where: { $0.count >= 3 && (model.real[$0] ?? .max) < maxRank })
    else {
      return false
    }
    let head = word.prefix(3)
    for neighbour in model.neighbours(of: word) {
      if let rank = model.real[neighbour], rank < 5_000,
        neighbour.hasPrefix(head), neighbour.hasSuffix(parsed.suffix)
      {
        return false
      }
    }
    return true
  }

  /// The reading that beats the typed word once the slips and the model's reading of the
  /// sentence are weighed together, if one does.
  static func weighed(
    _ heard: Heard,
    among others: [NextPiece.Candidate],
    by model: NextPiece,
    through channel: TypingChannel,
    rule: KeyboardSuggestions.Rule,
    isName: Bool = false
  ) -> NextPiece.Candidate? {
    let place = model.real[heard.key] ?? 0
    let inflected =
      (!heard.listed || place >= rule.rare)
      && isInflectedReal(heard.key, by: model, maxRank: rule.inflectRank)
    let isReal = heard.listed || inflected
    if isName, heard.key.hasSuffix("'s") || (isReal && (inflected || place < rule.rare)) {
      return nil
    }
    let maxRank = model.real.count
    let ownRank = rule.rankPrior == 0 ? 0 : -rule.rankPrior * log(Float((model.real[heard.key] ?? maxRank) + 2))
    let own =
      channel.score(of: heard.key, meaning: heard.key)
      + rule.hintWeight * heard.typed
      + rule.plainWeight * model.score(of: heard.key, after: heard.before, typed: "")
      + ownRank
    let ctx = Context(
      heard: heard,
      model: model,
      channel: channel,
      rule: rule,
      isName: isName,
      isReal: isReal,
      inflected: inflected,
      place: place,
      maxRank: maxRank,
      own: own
    )
    let meant = candidatePool(ctx, others: others)
    let hintedMap = Dictionary(others.map { ($0.word, $0.score) }, uniquingKeysWith: max)
    guard let top = bestWeighed(ctx, among: meant, hintedMap: hintedMap) else {
      return nil
    }
    guard let need = requiredLead(ctx, for: top.word) else {
      return nil
    }
    return top.score > own + need ? top : nil
  }

  private static func candidatePool(_ ctx: Context, others: [NextPiece.Candidate]) -> Set<String> {
    var pool = ctx.heard.neighbours
    if ctx.heard.reach >= 2, ctx.heard.key.count >= 4 {
      let existing = Set(pool)
      pool += ctx.model.trie.withinEdits(2, of: ctx.heard.key, limit: 24).filter { !existing.contains($0) }
    }
    var meant = Set(ctx.model.meant(by: ctx.heard.key, among: pool, through: ctx.channel, keep: ctx.rule.meant))
    meant.formUnion(NextPiece.confusions[ctx.heard.key] ?? [])
    meant.formUnion(others.map(\.word))
    meant.remove(ctx.heard.key)
    return meant
  }

  private static func bestWeighed(
    _ ctx: Context, among meant: Set<String>, hintedMap: [String: Float]
  ) -> NextPiece.Candidate? {
    let minNeed = minimumLead(ctx)
    var bestCandidate: NextPiece.Candidate?
    for word in meant where KeyboardSuggestions.contractions[word] == nil {
      let floor = max(ctx.own + minNeed, bestCandidate?.score ?? -.infinity)
      guard let total = scoreCandidate(word, in: ctx, hintedMap: hintedMap, floor: floor) else {
        continue
      }
      if let current = bestCandidate, (total, word) <= (current.score, current.word) { continue }
      bestCandidate = NextPiece.Candidate(word: word, score: total)
    }
    return bestCandidate
  }

  private static func scoreCandidate(
    _ word: String, in ctx: Context, hintedMap: [String: Float], floor: Float
  ) -> Float? {
    let key = ctx.heard.key
    let ed = NextPiece.edits(key, word)
    guard ed <= ctx.heard.reach else {
      return nil
    }
    var extra: Float =
      ctx.rule.rankPrior == 0
      ? 0 : -ctx.rule.rankPrior * log(Float((ctx.model.real[word] ?? ctx.maxRank) + 2))
    if ed == 2, !ctx.isReal { extra -= ctx.rule.unlistedEdit2 }
    if !ctx.isName, ctx.rule.firstDiffPenalty != 0, ctx.isReal, word.first != key.first {
      extra -= ctx.rule.firstDiffPenalty
    }
    let ch = ctx.channel.score(of: key, meaning: word) + extra
    guard ch > floor else {
      return nil
    }
    let p = ctx.model.score(of: word, after: ctx.heard.before, typed: "")
    if ctx.isName, key.count <= 6, p < ctx.rule.nameFluent {
      return nil
    }
    let partial = ch + ctx.rule.plainWeight * p
    guard partial > floor else {
      return nil
    }
    let h = hintedMap[word] ?? ctx.model.score(of: word, after: ctx.heard.before, typed: key)
    return partial + ctx.rule.hintWeight * h
  }

  private static func minimumLead(_ ctx: Context) -> Float {
    if ctx.isName {
      return !ctx.isReal ? min(ctx.rule.nameGate, ctx.rule.nameLax) : ctx.rule.nameRareGate
    }
    if ctx.isReal, ctx.inflected || ctx.place < ctx.rule.extremeDoubtRank {
      let base = ctx.heard.key.count <= 3 ? ctx.rule.gateShort : ctx.rule.gate
      return min(base, ctx.rule.gateConfusion)
    }
    return min(ctx.rule.lax, ctx.rule.stranger, ctx.rule.strangerShort)
  }

  private static func requiredLead(_ ctx: Context, for topWord: String) -> Float? {
    let key = ctx.heard.key
    let slips = key.count >= ctx.rule.longer ? 2 : 1
    let topEd = NextPiece.edits(key, topWord)
    let slip =
      key.count >= ctx.rule.long
      && (topEd <= slips || (topEd == 2 && ctx.channel.score(of: key, meaning: topWord) >= -6.0))
    let topRank = Float((ctx.model.real[topWord] ?? 0) + 1)
    let rareDoubted =
      ctx.place >= ctx.rule.rare && ctx.rule.doubt.map { Float(ctx.place) >= $0 * topRank } == true
    let extremeDoubted =
      ctx.rule.extremeDoubtRank > 0 && ctx.place >= ctx.rule.extremeDoubtRank
      && Float(ctx.place) >= ctx.rule.extremeDoubtRatio * topRank
    let doubted = ctx.heard.listed && !ctx.inflected && (rareDoubted || extremeDoubted)
    if ctx.isName {
      if !ctx.isReal {
        return slip ? ctx.rule.nameLax : ctx.rule.nameGate
      }
      return doubted ? ctx.rule.nameRareGate : nil
    }
    if ctx.isReal, !doubted {
      if NextPiece.confusions[key]?.contains(topWord) == true {
        return ctx.rule.gateConfusion
      }
      return key.count <= 3 ? ctx.rule.gateShort : ctx.rule.gate
    }
    if slip {
      return ctx.rule.lax
    }
    return key.count <= 4 ? ctx.rule.strangerShort : ctx.rule.stranger
  }
}
