// mutate-not-target: the Core ML model's search; its mutants move ties between float scores. NextPiece+Words is one.
import Accelerate
import CoreML
import Foundation
import Synchronization

/// The bundled word-piece model, a four-layer causal Transformer compiled for
/// Core ML and run on the CPU. It reads the pieces of the words before the
/// cursor and the letters typed of the current word, and spells out whole
/// words a piece at a time. Keep one instance alive.
nonisolated final class NextPiece: Sendable {
  struct Candidate: Equatable {
    let word: String
    /// Natural log of the model's probability for this whole word.
    let score: Float
  }

  private struct Predictor {
    let model: MLModel
    let tokens: MLMultiArray
    let hints: MLMultiArray
    let last: MLMultiArray
    let features: MLDictionaryFeatureProvider
    let options: MLPredictionOptions

    init(model: MLModel, vocabCount: Int) throws {
      self.model = model
      tokens = MLMultiArray(MLShapedArray<Int32>(repeating: 0, shape: [1, NextPiece.context]))
      hints = MLMultiArray(MLShapedArray<Int32>(repeating: 0, shape: [1, NextPiece.context, NextPiece.letters]))
      last = MLMultiArray(MLShapedArray<Int32>(repeating: 0, shape: [1]))
      features = try MLDictionaryFeatureProvider(dictionary: ["ids": tokens, "letters": hints, "last": last])
      let outputBacking = MLMultiArray(MLShapedArray<Float16>(repeating: 0, shape: [1, vocabCount]))
      let predictionOptions = MLPredictionOptions()
      predictionOptions.outputBackings = ["scores": outputBacking]
      options = predictionOptions
    }

    func predict(row: [Int32], seenCount: Int, from: Int, typed: [Int32]) -> [Float] {
      let tokenPtr = unsafe tokens.dataPointer.assumingMemoryBound(to: Int32.self)
      for index in 0..<NextPiece.context { unsafe tokenPtr[index] = row[index] }
      unsafe memset(hints.dataPointer, 0, NextPiece.context * NextPiece.letters * MemoryLayout<Int32>.stride)
      if !typed.isEmpty {
        let hintPtr = unsafe hints.dataPointer.assumingMemoryBound(to: Int32.self)
        // Every position that predicts a piece of this word sees the letters.
        for position in from..<seenCount {
          let base = position * NextPiece.letters
          for (offset, code) in typed.enumerated() { unsafe hintPtr[base + offset] = code }
        }
      }
      unsafe last.dataPointer.assumingMemoryBound(to: Int32.self)[0] = Int32(seenCount - 1)
      guard
        let output = try? model.prediction(from: features, options: options)
          .featureValue(for: "scores")?.multiArrayValue
      else {
        return []
      }
      if output.dataType == .float16 {
        let count = output.count
        return unsafe [Float](unsafeUninitializedCapacity: count) { buffer, initializedCount in
          var srcBuffer = unsafe vImage_Buffer(
            data: output.dataPointer, height: 1, width: vImagePixelCount(count), rowBytes: count * 2
          )
          var dstBuffer = unsafe vImage_Buffer(
            data: buffer.baseAddress, height: 1, width: vImagePixelCount(count), rowBytes: count * 4
          )
          unsafe vImageConvert_Planar16FtoPlanarF(&srcBuffer, &dstBuffer, 0)
          initializedCount = count
        }
      }
      return MLShapedArray<Float>(converting: output).scalars
    }
  }

  /// The extension is the sole owner of the model. Load it once on a worker.
  static let bundled: NextPiece? = {
    guard let folder = Bundle.main.resourceURL?.appending(path: "NextWord") else {
      return nil
    }
    return try? NextPiece(folder: folder)
  }()

  // Reuse both patterns across predictions. Regex itself is not Sendable.
  private static let tokenPatterns = Mutex(
    (
      excluded: /\S*(?:@|https?:|www\.|\d)\S*|<[^>]*>/,
      englishWord: /[a-z]+(?:'[a-z]+)?/
    )
  )

  private static let context = 16
  private static let letters = 16
  private static let start = 1
  private static let end = "</w>"
  /// How many answered questions are kept before hinted rows are cleared.
  private static let remembered = 192
  private static let maxCachedWords = 2_048

  /// Each piece's letters, without the marker that ends a word.
  private let text: [String]
  private let ends: [Bool]
  private let ids: [String: Int]
  private let ranks: [String: Int]
  /// The words the model was trained to complete; a Space is only ever put between these.
  let known: Set<String>
  /// Every word taken to be a real one, commonest first: the model's own list and
  /// the frequent words of its training text. The value is the word's rank.
  let real: [String: Int]
  /// Core ML's model and reusable input buffers are not Sendable, so one prediction runs at a time.
  private let model: Mutex<Predictor>
  /// The rows already worked out for the word being typed. Its candidates share
  /// their first pieces, so most of a word's questions are repeats.
  private let answers = Mutex<[[Int32]: [Float]]>([:])
  /// Cached BPE piece ids for recently tokenized words.
  private let pieceCache = Mutex<[String: [Int]]>([:])
  /// Most recent tokenized context before the current word.
  private let contextCache = Mutex<(context: String, pieces: [Int])?>(nil)

  init(folder: URL) throws {
    let data = try Data(contentsOf: folder.appending(path: "tokenizer.json"))
    guard let file = try JSONSerialization.jsonObject(with: data) as? [String: Any],
      let table = file["model"] as? [String: Any],
      let vocab = table["vocab"] as? [String: Int],
      let merges = table["merges"] as? [[String]],
      vocab["<unk>"] == 0, vocab["<s>"] == Self.start
    else {
      throw CocoaError(.fileReadCorruptFile)
    }
    var names = [String](repeating: "", count: vocab.count)
    for (name, id) in vocab where names.indices.contains(id) { names[id] = name }
    ends = names.map { $0.hasSuffix(Self.end) }
    text = names.map { $0.hasSuffix(Self.end) ? String($0.dropLast(Self.end.count)) : $0 }
    ids = vocab
    ranks = Dictionary(
      merges.enumerated().compactMap { rank, pair in pair.count == 2 ? (pair[0] + " " + pair[1], rank) : nil }
    ) { first, _ in first }
    let words = try String(contentsOf: folder.appending(path: "words.txt"), encoding: .utf8)
    known = Set(words.split(separator: "\n").dropFirst().map(String.init))
    let lexicon = (try? String(contentsOf: folder.appending(path: "lexicon.txt"), encoding: .utf8)) ?? ""
    let lexiconWords = lexicon.split(separator: "\n")
    var ranked: [String: Int] = [:]
    ranked.reserveCapacity(lexiconWords.count + known.count)
    for slice in lexiconWords {
      let word = String(slice)
      if ranked[word] == nil { ranked[word] = ranked.count }
    }
    for word in known.sorted() where ranked[word] == nil { ranked[word] = ranked.count }
    real = ranked
    let configuration = MLModelConfiguration()
    configuration.computeUnits = .cpuOnly
    let loaded = try MLModel(contentsOf: folder.appending(path: "nextpiece.mlmodelc"), configuration: configuration)
    func shape(_ feature: MLFeatureDescription?) -> [Int] {
      feature?.multiArrayConstraint?.shape.map(\.intValue) ?? []
    }
    let description = loaded.modelDescription
    guard shape(description.inputDescriptionsByName["ids"]) == [1, Self.context],
      shape(description.inputDescriptionsByName["letters"]) == [1, Self.context, Self.letters],
      shape(description.outputDescriptionsByName["scores"]) == [1, vocab.count]
    else {
      throw CocoaError(.fileReadCorruptFile)
    }
    model = Mutex(try Predictor(model: loaded, vocabCount: vocab.count))
  }

  private static func codes(_ typed: String) -> [Int32] {
    typed.unicodeScalars.prefix(letters).map { scalar in
      scalar == "'" ? 27 : (97...122).contains(scalar.value) ? Int32(scalar.value) - 96 : 0
    }
  }

  /// The positions of the highest scores, best first, without sorting the whole row.
  static func best(_ count: Int, of row: [Float], skip: Int = 0) -> [Int] {
    guard skip < row.count else {
      return []
    }
    var top: [Int] = []
    top.reserveCapacity(count + 1)
    for index in skip..<row.count where top.count < count || row[index] > row[top[top.count - 1]] {
      let slot = top.firstIndex { row[index] > row[$0] } ?? top.count
      top.insert(index, at: slot)
      if top.count > count { top.removeLast() }
    }
    return top
  }

  /// One word as pieces: start from its letters and join the pair learned
  /// earliest, until no learned pair is left.
  func pieces(of word: String) -> [Int] {
    if let cached = pieceCache.withLock({ $0[word] }) {
      return cached
    }
    var symbols = word.map(String.init)
    guard !symbols.isEmpty else {
      return []
    }
    symbols[symbols.count - 1] += Self.end
    while symbols.count > 1 {
      var best: (rank: Int, at: Int)?
      for index in 0..<(symbols.count - 1) {
        if let rank = ranks[symbols[index] + " " + symbols[index + 1]], rank < (best?.rank ?? .max) {
          best = (rank, index)
        }
      }
      guard let best else {
        break
      }
      let first = symbols[best.at]
      let second = symbols[best.at + 1]
      var merged: [String] = []
      merged.reserveCapacity(symbols.count)
      var index = 0
      while index < symbols.count {
        if index + 1 < symbols.count, symbols[index] == first, symbols[index + 1] == second {
          merged.append(first + second)
          index += 2
        } else {
          merged.append(symbols[index])
          index += 1
        }
      }
      symbols = merged
    }
    let result = symbols.map { ids[$0] ?? 0 }
    pieceCache.withLock { cache in
      if cache.count >= Self.maxCachedWords { cache.removeAll(keepingCapacity: true) }
      cache[word] = result
    }
    return result
  }

  /// The pieces of the words before the cursor, opened by the start marker
  /// when the whole message fits.
  func read(_ context: String) -> [Int] {
    if let cached = contextCache.withLock({ $0?.context == context ? $0?.pieces : nil }) {
      return cached
    }
    let words = Self.tokenPatterns.withLock { patterns in
      let lowered = context.lowercased().replacingOccurrences(of: "’", with: "'")
      // Don't bridge words across a number, URL or email into a phantom bigram
      // (e.g. "in 10 mins" must not read as "in mins" → "in mind").
      let tail = lowered.matches(of: patterns.excluded).last.map { lowered[$0.range.upperBound...] } ?? lowered[...]
      return
        tail
        .matches(of: patterns.englishWord)
        .suffix(Self.context)
        .map { String($0.output) }
    }
    let all = words.flatMap(pieces)
    let result = all.count < Self.context ? [Self.start] + all : Array(all.suffix(Self.context))
    contextCache.withLock { $0 = (context, result) }
    return result
  }

  /// The log-probability of every piece after `before` and the part of the
  /// current word already spelled, given what is typed of that word.
  private func scores(after before: [Int], part: [Int], typed: [Int32]) -> [Float] {
    guard !Task.isCancelled else {
      return []
    }
    let seen = (before + part).suffix(Self.context)
    var row = seen.map(Int32.init)
    row += [Int32](repeating: 0, count: Self.context - row.count)
    let from = max(0, seen.count - 1 - part.count)
    // One question put to the model: the pieces it reads, then the letters shown and from where.
    var asked: [Int32] = []
    asked.reserveCapacity(Self.context + 1 + typed.count)
    asked.append(contentsOf: row)
    asked.append(Int32(typed.isEmpty ? 0 : from))
    asked.append(contentsOf: typed)
    if let answered = answers.withLock({ $0[asked] }) {
      return answered
    }
    // Everything Core ML touches stays inside the lock, reusing pre-allocated input buffers.
    let scores = model.withLock { $0.predict(row: row, seenCount: seen.count, from: from, typed: typed) }
    guard !scores.isEmpty else {
      return []
    }
    answers.withLock { known in
      if known.count >= Self.remembered {
        // Keep unhinted context rows only while at least half the cache stays free for hinted rows.
        let unhinted = known.filter { $0.key.count == Self.context + 1 }
        known = unhinted.count <= Self.remembered / 2 ? unhinted : [:]
      }
      known[asked] = scores
    }
    return scores
  }
}

nonisolated extension NextPiece {
  /// The likeliest whole words to come next, best first.
  func suggest(after before: [Int], typed: String, keep: Int = 3, beams: Int = 5) -> [Candidate] {
    let hint = Self.codes(typed)
    var done: [(score: Float, part: [Int])] = []
    var live: [(score: Float, part: [Int])] = [(0, [])]
    for _ in 0..<4 where !live.isEmpty && !Task.isCancelled {
      var next: [(score: Float, part: [Int])] = []
      for beam in live {
        let row = scores(after: before, part: beam.part, typed: hint)
        guard row.count == text.count else {
          return []
        }
        let top = Self.best(beams, of: row, skip: Self.start + 1)
        for piece in top {
          let entry = (score: beam.score + row[piece], part: beam.part + [piece])
          if ends[piece] { done.append(entry) } else { next.append(entry) }
        }
      }
      done = Array(done.sorted { $0.score > $1.score }.prefix(keep))
      let floor = done.count == keep ? done[keep - 1].score : -.infinity
      live = Array(next.filter { $0.score > floor }.sorted { $0.score > $1.score }.prefix(beams))
    }
    return done.map { Candidate(word: $0.part.map { text[$0] }.joined(), score: $0.score) }
  }

  /// The model's log-probability for one given word.
  func score(of word: String, after before: [Int], typed: String) -> Float {
    score(pieces: pieces(of: word), after: before, typed: typed)
  }

  private func score(pieces wordPieces: [Int], after before: [Int], typed: String) -> Float {
    let hint = Self.codes(typed)
    var total: Float = 0
    var part: [Int] = []
    for piece in wordPieces {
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
      let wordPieces = pieces(of: word)
      total += score(pieces: wordPieces, after: seen, typed: typed ? word : "")
      seen += wordPieces
    }
    return total
  }
}
