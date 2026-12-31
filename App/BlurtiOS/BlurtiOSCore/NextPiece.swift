// mutate-not-target: the Core ML model's search; its mutants move ties between float scores. NextPiece+Words is one.
import Accelerate
import CoreML
import Foundation
import Synchronization

/// The bundled word-piece model, a five-layer causal Transformer with
/// character-convolution letter-hint conditioning compiled for Core ML and run
/// on the CPU. It reads the pieces of the words before the cursor and the
/// letters typed of the current word, and spells out whole words a piece at a
/// time. Keep one instance alive.
nonisolated final class NextPiece: Sendable {
  struct Candidate: Equatable {
    let word: String
    /// Natural log of the model's probability for this whole word.
    let score: Float
  }

  private struct TokenizerFile: Decodable {
    struct Model: Decodable {
      let vocab: [String: Int]
      let merges: [[String]]
    }

    let model: Model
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
      guard seenCount > 0 else {
        return []
      }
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

  private struct AnswerCache {
    var values: [[Int32]: [Float]] = [:]
    var order: [[Int32]] = []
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

  static let context = 16
  static let letters = 16
  static let start = 1
  private static let end = "</w>"
  /// How many answered questions are kept before old entries are trimmed.
  private static let remembered = 512
  private static let cachedPiecesLimit = 4_096

  /// Each piece's letters, without the marker that ends a word.
  let text: [String]
  let ends: [Bool]
  private let ids: [String: Int]
  private let ranks: [String: Int]
  /// The words the model was trained to complete; a Space is only ever put between these.
  let known: Set<String>
  /// Every word taken to be a real one, commonest first: the model's own list and
  /// the frequent words of its training text. The value is the word's rank.
  let real: [String: Int]
  /// Prefix and edit-distance index over `known` and common lexicon words, weighted by rank.
  let trie: NextPieceTrie
  /// Data-driven proper nouns, brands, accented loanwords, and two-word proper-noun phrases.
  let properNouns: KeyboardProperNouns
  /// Core ML's model and reusable input buffers are not Sendable, so one prediction runs at a time.
  private let model: Mutex<Predictor>
  /// The rows already worked out for the word being typed. Its candidates share
  /// their first pieces, so most of a word's questions are repeats.
  private let answers = Mutex<AnswerCache>(AnswerCache())
  /// Memoized BPE tokenizations of frequently seen words.
  private let pieceCache = Mutex<[String: [Int]]>([:])
  /// Most recent tokenized context before the current word.
  private let contextCache = Mutex<(context: String, pieces: [Int])?>(nil)

  init(folder: URL) throws {
    let data = try Data(contentsOf: folder.appending(path: "tokenizer.json"))
    let table: TokenizerFile.Model
    do {
      table = try JSONDecoder().decode(TokenizerFile.self, from: data).model
    } catch {
      throw CocoaError(.fileReadCorruptFile)
    }
    let vocab = table.vocab
    let merges = table.merges
    guard vocab["<unk>"] == 0, vocab["<s>"] == Self.start else {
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
    let knownWords = Set(words.split(separator: "\n").dropFirst().map(String.init))
    known = knownWords
    let lexicon = (try? String(contentsOf: folder.appending(path: "lexicon.txt"), encoding: .utf8)) ?? ""
    let lexiconWords = lexicon.split(separator: "\n")
    var ranked: [String: Int] = [:]
    ranked.reserveCapacity(lexiconWords.count + knownWords.count)
    for slice in lexiconWords {
      let word = String(slice)
      if ranked[word] == nil { ranked[word] = ranked.count }
    }
    for word in knownWords.sorted() where ranked[word] == nil { ranked[word] = ranked.count }
    real = ranked
    let trieWords = ranked.compactMap { word, rank in
      (rank < 50_000 || knownWords.contains(word)) ? (word, rank) : nil
    }
    trie = NextPieceTrie(words: trieWords)
    let truecase = (try? String(contentsOf: folder.appending(path: "truecase.txt"), encoding: .utf8)) ?? ""
    properNouns = KeyboardProperNouns(contents: truecase)
    model = Mutex(try Self.makePredictor(folder: folder, vocabSize: vocab.count))
  }
}

nonisolated extension NextPiece {
  private static func makePredictor(folder: URL, vocabSize: Int) throws -> Predictor {
    let configuration = MLModelConfiguration()
    configuration.computeUnits = .cpuOnly
    let loaded = try MLModel(contentsOf: folder.appending(path: "nextpiece.mlmodelc"), configuration: configuration)
    func shape(_ feature: MLFeatureDescription?) -> [Int] {
      feature?.multiArrayConstraint?.shape.map(\.intValue) ?? []
    }
    let description = loaded.modelDescription
    guard shape(description.inputDescriptionsByName["ids"]) == [1, Self.context],
      shape(description.inputDescriptionsByName["letters"]) == [1, Self.context, Self.letters],
      shape(description.outputDescriptionsByName["scores"]) == [1, vocabSize]
    else {
      throw CocoaError(.fileReadCorruptFile)
    }
    return try Predictor(model: loaded, vocabCount: vocabSize)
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
    let encoded = symbols.map { ids[$0] ?? 0 }
    pieceCache.withLock { cache in
      if cache.count >= Self.cachedPiecesLimit { cache.removeAll(keepingCapacity: true) }
      cache[word] = encoded
    }
    return encoded
  }

  /// The pieces of the words before the cursor, opened by the start marker
  /// when the whole message fits.
  func read(_ context: String) -> [Int] {
    if let cached = contextCache.withLock({ $0?.context == context ? $0?.pieces : nil }) {
      return cached
    }
    let words = Self.tokenPatterns.withLock { patterns in
      let lowered = context.normalizedApostropheLowercased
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
  func scores(after before: [Int], part: [Int], typed: [Int32]) -> [Float] {
    guard !Task.isCancelled else {
      return []
    }
    let seen = (before + part).suffix(Self.context)
    guard !seen.isEmpty else {
      return []
    }
    var row = seen.map(Int32.init)
    row += [Int32](repeating: 0, count: Self.context - row.count)
    let from = max(0, seen.count - 1 - part.count)
    var asked: [Int32] = []
    // Include seen.count because 0 is both padding and the <unk> token id.
    asked.reserveCapacity(Self.context + 2 + typed.count)
    asked.append(contentsOf: row)
    asked.append(Int32(seen.count))
    asked.append(Int32(typed.isEmpty ? 0 : from))
    asked.append(contentsOf: typed)
    if let answered = answers.withLock({ $0.values[asked] }) {
      return answered
    }
    let scores = model.withLock { $0.predict(row: row, seenCount: seen.count, from: from, typed: typed) }
    guard !scores.isEmpty else {
      return []
    }
    answers.withLock { cache in
      if cache.values.count >= Self.remembered {
        let dropCount = cache.order.count / 2
        for old in cache.order.prefix(dropCount) { cache.values.removeValue(forKey: old) }
        cache.order.removeFirst(dropCount)
      }
      cache.values[asked] = scores
      cache.order.append(asked)
    }
    return scores
  }
}
