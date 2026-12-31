// mutate-not-target: Core ML beam search and scoring over float probabilities; ties are untestable.

nonisolated extension NextPiece {
  private struct MultiCandidate {
    let bound: Float
    let word: String
    let hinted: Float?
  }

  private struct PrefixCollector {
    let hintedRow: [Float]
    let plainRow: [Float]
    let mix: Float
    var seen = Set<String>()
    var ranked: [Candidate] = []
    var multi: [MultiCandidate] = []

    mutating func add(words: [Candidate], by model: NextPiece, useCandidateHint: Bool = true) {
      for candidate in words where !seen.contains(candidate.word) {
        let encoded = model.pieces(of: candidate.word)
        guard let first = encoded.first, first > NextPiece.start else {
          continue
        }
        seen.insert(candidate.word)
        let bound = mix * hintedRow[first] + (1 - mix) * plainRow[first]
        if encoded.count == 1 {
          let h = useCandidateHint ? candidate.score : hintedRow[first]
          ranked.append(Candidate(word: candidate.word, score: mix * h + (1 - mix) * plainRow[first]))
        } else {
          let hinted: Float? = useCandidateHint ? candidate.score : nil
          multi.append(MultiCandidate(bound: bound, word: candidate.word, hinted: hinted))
        }
      }
    }
  }

  static func codes(_ typed: String) -> [Int32] {
    typed.unicodeScalars.prefix(letters).map { scalar in
      scalar == "'" ? 27 : (97...122).contains(scalar.value) ? Int32(scalar.value) - 96 : 0
    }
  }

  /// The positions of the highest scores, best first, without sorting the whole row.
  static func best(_ count: Int, of row: [Float]) -> [Int] {
    best(count, of: row) { _ in true }
  }

  /// Pick the best `count` indices matching a predicate without sorting the whole row.
  static func best(_ count: Int, of row: [Float], where include: (Int) -> Bool) -> [Int] {
    var top: [Int] = []
    top.reserveCapacity(count + 1)
    for index in row.indices where include(index) && (top.count < count || row[index] > row[top[top.count - 1]]) {
      let slot = top.firstIndex { row[index] > row[$0] } ?? top.count
      top.insert(index, at: slot)
      if top.count > count { top.removeLast() }
    }
    return top
  }

  /// The likeliest whole words to come next, best first.
  /// Selects top terminal and non-terminal pieces separately so single-piece words
  /// cannot crowd out multi-piece words (e.g. "developer", "jelly") or starve `keep`.
  func suggest(after before: [Int], typed: String, keep: Int = 3, beams: Int = 5) -> [Candidate] {
    let hint = Self.codes(typed)
    var done: [(score: Float, part: [Int])] = []
    var live: [(score: Float, part: [Int])] = [(0, [])]
    let terminalCount = max(keep, beams)
    for _ in 0..<4 where !live.isEmpty && !Task.isCancelled {
      var next: [(score: Float, part: [Int])] = []
      for beam in live {
        var row = scores(after: before, part: beam.part, typed: hint)
        guard row.count == text.count else {
          return []
        }
        row[0] = -.infinity
        row[Self.start] = -.infinity
        for piece in Self.best(terminalCount, of: row, where: { ends[$0] }) {
          done.append((score: beam.score + row[piece], part: beam.part + [piece]))
        }
        let currentFloor = done.count >= keep ? done.sorted { $0.score > $1.score }[keep - 1].score : -.infinity
        for piece in Self.best(beams, of: row, where: { !ends[$0] && beam.score + row[$0] > currentFloor }) {
          next.append((score: beam.score + row[piece], part: beam.part + [piece]))
        }
      }
      var bestByWord: [String: (score: Float, part: [Int])] = [:]
      for entry in done {
        let word = entry.part.map { text[$0] }.joined()
        if let existing = bestByWord[word], existing.score >= entry.score { continue }
        bestByWord[word] = entry
      }
      done = Array(bestByWord.values.sorted { $0.score > $1.score }.prefix(keep))
      let floor = done.count == keep ? done[keep - 1].score : -.infinity
      live = Array(next.filter { $0.score > floor }.sorted { $0.score > $1.score }.prefix(beams))
    }
    return done.map { Candidate(word: $0.part.map { text[$0] }.joined(), score: $0.score) }
  }

  /// Prefix completions for `typed` combining beam-search continuations, cached depth-0
  /// single-piece logits, and common multi-piece trie words under `mix * hinted + (1 - mix) * plain`.
  func prefixCompletions(
    after before: [Int], typed: String, beam: [Candidate] = [], keep: Int = 4, mix: Float = 0.5
  ) -> [Candidate] {
    guard typed.count >= 3 else {
      return []
    }
    let hintedRow = scores(after: before, part: [], typed: Self.codes(typed))
    let plainRow = scores(after: before, part: [], typed: [])
    guard hintedRow.count == text.count, plainRow.count == text.count else {
      return []
    }
    var collector = PrefixCollector(hintedRow: hintedRow, plainRow: plainRow, mix: mix)
    let beamMatches = beam.filter { $0.word.count > typed.count && $0.word.hasPrefix(typed) }
    collector.add(words: beamMatches, by: self)
    let singlePieces = Self.best(12, of: hintedRow) { idx in
      idx > Self.start && ends[idx] && text[idx].count > typed.count && text[idx].hasPrefix(typed)
    }
    for idx in singlePieces where real[text[idx]] != nil {
      if collector.seen.insert(text[idx]).inserted {
        collector.ranked.append(
          Candidate(word: text[idx], score: mix * hintedRow[idx] + (1 - mix) * plainRow[idx])
        )
      }
    }
    let trieCandidates = trie.prefixes(of: typed, limit: 12).map { Candidate(word: $0, score: 0) }
    collector.add(words: trieCandidates, by: self, useCandidateHint: false)
    let beamMulti = collector.multi.filter { $0.hinted != nil }
    let trieMulti = collector.multi.filter { $0.hinted == nil }.sorted { $0.bound > $1.bound }
    for item in beamMulti + trieMulti.prefix(6) {
      let h = item.hinted ?? score(of: item.word, after: before, typed: typed)
      let p = score(of: item.word, after: before, typed: "")
      collector.ranked.append(Candidate(word: item.word, score: mix * h + (1 - mix) * p))
    }
    collector.ranked.sort { $0.score > $1.score }
    return Array(collector.ranked.prefix(keep))
  }

  /// The model's log-probability for one given word.
  func score(of word: String, after before: [Int], typed: String) -> Float {
    let hint = Self.codes(typed)
    var total: Float = 0
    var part: [Int] = []
    for piece in pieces(of: word) {
      let row = scores(after: before, part: part, typed: hint)
      guard row.indices.contains(piece), piece > Self.start else {
        return -.infinity
      }
      total += row[piece]
      part.append(piece)
    }
    return total
  }

  /// The model's log-probability for these words one after another. With `typed`, each is
  /// scored as typed exactly; without, by the words before it alone.
  func score(ofAll words: [String], after before: [Int], typed: Bool) -> Float {
    var total: Float = 0
    var seen = before
    for word in words {
      total += score(of: word, after: seen, typed: typed ? word : "")
      seen += pieces(of: word)
    }
    return total
  }
}
