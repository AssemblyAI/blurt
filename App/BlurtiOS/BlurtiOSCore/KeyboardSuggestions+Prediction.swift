// mutate-not-target: comparisons of the bundled model's scores, where a mutant only moves a tie.
import Foundation

extension KeyboardSuggestions {
  /// Only the bounded text snapshot and the on-device model cross actors.
  /// The document proxy and every text edit stay on the main actor.
  nonisolated struct Prediction: Sendable {
    enum Result: Sendable {
      case next([NextPiece.Candidate])
      case word(String, Reading, [String])
    }

    let model: NextPiece
    let rule: Rule
    let input: Input
    let previous: Previous?

    @concurrent
    func predict() async -> Result {
      evaluate()
    }

    func evaluate() -> Result {
      let key = input.key
      let before = model.read(input.context)
      let found = model.suggest(after: before, typed: key, keep: 6).filter { model.real[$0.word] != nil }
      guard !key.isEmpty, !Task.isCancelled else {
        return .next(found)
      }
      let isName = input.word.first?.isUppercase == true && !input.context.isEmpty && !input.capitalizesNextWord
      let reading = Reading(of: key, after: before, among: found, by: model, rule: rule, isName: isName)
      guard !Task.isCancelled else {
        return .word(key, reading, [])
      }
      return .word(key, reading, isName ? [] : revision(key))
    }

    /// A Space struck one letter early or late, or inside a single word, leaves two words to mend together.
    private func revision(_ key: String) -> [String] {
      guard let previous, previous.allowMerge, input.word.first?.isLowercase == true else {
        return []
      }
      let currentUnknown = !model.known.contains(key)
      let prevUnknown = !model.known.contains(previous.typed.word.lowercased())
      guard currentUnknown || prevUnknown || (previous.typed.word.count <= 4 && key.count >= 3) else {
        return []
      }
      let shifts = previous.shifts(with: key).filter { candidate in
        candidate.allSatisfy(model.known.contains)
          && (candidate.count > 1 || currentUnknown || prevUnknown || model.real[key] == nil)
      }
      guard !shifts.isEmpty else {
        return []
      }
      let before = model.read(previous.typed.context)
      let keptPlain = model.score(ofAll: [previous.committed.lowercased(), key], after: before, typed: false)
      let mergeLead: Float = currentUnknown || prevUnknown ? 0 : rule.split
      let moved =
        shifts
        .map { words -> (words: [String], score: Float) in
          let s = model.score(ofAll: words, after: before, typed: false)
          let floor: Float = words.count == 1 ? -12.0 : -7.5 * Float(words.count)
          return (words: words, score: s >= floor ? s : -.infinity)
        }
        .max { $0.score < $1.score }
      guard let moved, moved.score > keptPlain + (moved.words.count == 1 ? mergeLead : 1.0) else {
        return []
      }
      return moved.words
    }
  }

  /// A previous word is read again once the word after it is known,
  /// so "went form the" can become "went from the", "it was there idea" can
  /// become "it was their idea", and "fomr teh office" can become "from the office".
  nonisolated struct LookBack: Sendable {
    private struct Context {
      let before: [Int]
      let later: [String]
      let committedIsKey: Bool
      let keyListed: Bool
      let keptNext: Float
      let kept: Float
      let plainKept: Float
      let confusedSet: Set<String>
      let bareKey: String
    }

    let model: NextPiece
    let previous: Input
    let key: String
    let committed: String
    let word: String
    let rule: Rule
    let lead: Float

    @MainActor
    static func make(
      model: NextPiece,
      previous: Previous,
      word: String,
      rule: Rule,
      vocabulary: KeyboardVocabulary,
      rejected: Set<String> = []
    ) -> Self? {
      guard let baseLead = rule.back else {
        return nil
      }
      let raw = previous.typed.word
      let properNoun =
        raw.first?.isUppercase == true && !previous.typed.context.isEmpty && !previous.typed.capitalizesNextWord
      let typedKey = previous.typed.key
      let committedKey = previous.committed.normalizedApostropheLowercased
      let allowName = properNoun && model.real[typedKey] == nil && !typedKey.hasSuffix("'s")
      guard typedKey.count > 1, !properNoun || allowName,
        raw.dropFirst().allSatisfy({ $0.isLowercase || $0 == "’" || $0 == "'" }),
        !vocabulary.contains(typedKey), !vocabulary.contains(committedKey),
        !rejected.contains(typedKey), !rejected.contains(committedKey)
      else {
        return nil
      }
      return Self(
        model: model,
        previous: previous.typed,
        key: typedKey,
        committed: committedKey,
        word: word,
        rule: rule,
        lead: typedKey.count <= 3 ? rule.short : baseLead
      )
    }

    @concurrent
    func predict() async -> String? {
      evaluate()
    }

    func evaluate() -> String? {
      let later = word.normalizedApostropheLowercased.split(separator: " ").map(String.init)
      guard !later.isEmpty else {
        return nil
      }
      let committedIsKey = committed == key
      if committedIsKey, model.real[later[0]] == nil {
        return nil
      }
      let inLex = model.real[key] != nil
      let place = model.real[key] ?? 0
      let inflected =
        (!inLex || place >= rule.rare)
        && KeyboardSuggestions.Reading.isInflectedReal(key, by: model, maxRank: rule.inflectRank)
      if committedIsKey, inflected {
        return nil
      }
      let before = model.read(previous.context)
      let keptNext = nextPlainScore(committed, followedBy: later)
      let ctx = Context(
        before: before,
        later: later,
        committedIsKey: committedIsKey,
        keyListed: inLex || inflected,
        keptNext: keptNext,
        kept: previousScore(committed, after: before) + keptNext,
        plainKept: model.score(of: committed, after: before, typed: "") + keptNext,
        confusedSet: confusions(),
        bareKey: key.replacing("'", with: "")
      )
      var bestWord: String?
      var bestMargin: Float = 0
      for candidate in candidatePool(including: ctx.confusedSet)
      where candidate != committed && KeyboardSuggestions.contractions[candidate] == nil {
        if let margin = candidateMargin(candidate, in: ctx, bestMargin: bestMargin) {
          bestMargin = margin
          bestWord = candidate
        }
      }
      guard let bestWord else {
        return nil
      }
      return KeyboardSuggestions.shown(bestWord, for: previous, properNouns: model.properNouns) + " " + word
    }

    private func candidateMargin(_ candidate: String, in ctx: Context, bestMargin: Float) -> Float? {
      let sameBare = candidate.replacing("'", with: "") == ctx.bareKey
      // Only apply the loose apostrophe shortcut when restoring an omitted apostrophe
      // or reverting an auto-inserted apostrophe — never delete one the user typed.
      let isApos =
        sameBare
        && ((!key.contains("'") && candidate.contains("'"))
          || (!ctx.committedIsKey && committed.contains("'") && !candidate.contains("'")))
      let needed = requiredLead(for: candidate, isApos: isApos, keyListed: ctx.keyListed, confused: ctx.confusedSet)
      let base = isApos ? ctx.plainKept : ctx.kept
      let firstDiffPen: Float =
        (!isApos && ctx.committedIsKey && ctx.keyListed && candidate.first != key.first)
        ? rule.backFirstDiffPenalty : 0
      let threshold = base + needed + bestMargin
      // Exact branch-and-bound: nextPlain <= 0 ALWAYS, so skip the expensive
      // second-word forward pass whenever previousScore alone cannot beat threshold.
      let p =
        isApos
        ? model.score(of: candidate, after: ctx.before, typed: "")
        : previousScore(candidate, after: ctx.before) - firstDiffPen
      guard p > threshold else {
        return nil
      }
      let nextScore = nextPlainScore(candidate, followedBy: ctx.later)
      if !isApos, ctx.committedIsKey, nextScore - ctx.keptNext < rule.backMinNextGain {
        return nil
      }
      let margin = p + nextScore - (base + needed)
      return margin > bestMargin ? margin : nil
    }

    private func previousScore(_ candidate: String, after before: [Int]) -> Float {
      let hinted = model.score(of: candidate, after: before, typed: key)
      guard let channel = rule.channel else {
        return hinted
      }
      let plain = model.score(of: candidate, after: before, typed: "")
      return rule.backChannelWeight * channel.score(of: key, meaning: candidate)
        + rule.backHintWeight * hinted
        + rule.backPlainWeight * plain
    }

    private func nextPlainScore(_ candidate: String, followedBy later: [String]) -> Float {
      let written = KeyboardSuggestions.shown(candidate, for: previous, properNouns: model.properNouns)
      return model.score(ofAll: later, after: model.read(previous.context + written + " "), typed: false)
    }

    private func confusions() -> Set<String> {
      var set = NextPiece.confusions[key] ?? []
      if committed != key, let extra = NextPiece.confusions[committed] { set.formUnion(extra) }
      return set
    }

    private func candidatePool(including confusedSet: Set<String>) -> [String] {
      let neighbours = model.neighbours(of: key)
      var pool =
        rule.channel.map { model.meant(by: key, among: neighbours, through: $0, keep: rule.tried) }
        ?? Array(neighbours.prefix(rule.tried))
      for entry in confusedSet where !pool.contains(entry) { pool.append(entry) }
      return pool
    }

    private func requiredLead(
      for candidate: String, isApos: Bool, keyListed: Bool, confused: Set<String>
    ) -> Float {
      if isApos {
        return rule.backApostrophe
      }
      if committed != key {
        return 0.5
      }
      if !keyListed {
        return rule.backUnlisted
      }
      return confused.contains(candidate) ? rule.backConfusion : lead
    }
  }

  /// Score the preceding word while Space is held. No edit until release,
  /// when correct(before:in:) rechecks the document, selection and spelling.
  package func prepareSpace() {
    cancelSpace()
    guard previous != nil, let input, !input.word.isEmpty else {
      return
    }
    spaceTask = Task { [weak self, prediction = pending] in
      await prediction?.value
      guard !Task.isCancelled, let request = self?.lookBack(input) else {
        return
      }
      let replacement = await request.predict()
      guard !Task.isCancelled else {
        return
      }
      self?.preparedSpace = (request.word, replacement)
    }
  }

  package func cancelSpace() {
    spaceTask?.cancel()
    spaceTask = nil
    preparedSpace = nil
  }

  func lookBack(_ current: Input) -> LookBack? {
    guard let predictor, let previous, !current.word.isEmpty, current.after.isEmpty,
      !previous.committed.contains(" "), previous.matches(current), canRevise(current)
    else {
      return nil
    }
    return LookBack.make(
      model: predictor,
      previous: previous,
      word: correction ?? current.word,
      rule: rule,
      vocabulary: vocabulary,
      rejected: rejected
    )
  }

  func replacement(for input: Input) -> String? {
    guard let request = lookBack(input) else {
      return nil
    }
    if let preparedSpace, preparedSpace.word == request.word {
      return preparedSpace.replacement
    }
    cancelSpace()
    return request.evaluate()
  }
}
