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

  private struct Runner {
    let model: MLModel
    let ids: MLMultiArray
    let letters: MLMultiArray
    let last: MLMultiArray
    let features: MLDictionaryFeatureProvider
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
  /// Core ML's model and reusable input buffers are not Sendable, so one prediction runs at a time.
  private let runner: Mutex<Runner>
  /// The rows already worked out for the word being typed. Its candidates share
  /// their first pieces, so most of a word's questions are repeats.
  private let answers = Mutex<AnswerCache>(AnswerCache())
  /// Memoized BPE tokenizations of frequently seen words.
  private let pieceCache = Mutex<[String: [Int]]>([:])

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
    let knownWords = Set(words.split(separator: "\n").dropFirst().map(String.init))
    known = knownWords
    let lexicon = (try? String(contentsOf: folder.appending(path: "lexicon.txt"), encoding: .utf8)) ?? ""
    var ranked: [String: Int] = [:]
    for word in lexicon.split(separator: "\n") where ranked[String(word)] == nil { ranked[String(word)] = ranked.count }
    for word in knownWords.sorted() where ranked[word] == nil { ranked[word] = ranked.count }
    real = ranked
    let trieWords = ranked.compactMap { word, rank in
      (rank < 50_000 || knownWords.contains(word)) ? (word, rank) : nil
    }
    trie = NextPieceTrie(words: trieWords)
    runner = Mutex(try Self.makeRunner(folder: folder, vocabSize: vocab.count))
  }

  private static func makeRunner(folder: URL, vocabSize: Int) throws -> Runner {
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
    let idsArray = try MLMultiArray(shape: [1, 16], dataType: .int32)
    let lettersArray = try MLMultiArray(shape: [1, 16, 16], dataType: .int32)
    let lastArray = try MLMultiArray(shape: [1], dataType: .int32)
    let features = try MLDictionaryFeatureProvider(dictionary: [
      "ids": idsArray, "letters": lettersArray, "last": lastArray,
    ])
    return Runner(model: loaded, ids: idsArray, letters: lettersArray, last: lastArray, features: features)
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
    let words = Self.tokenPatterns.withLock { patterns in
      context
        .lowercased()
        .replacingOccurrences(of: "’", with: "'")
        .replacing(patterns.excluded, with: " ")
        .matches(of: patterns.englishWord)
        .suffix(Self.context)
        .map { String($0.output) }
    }
    let all = words.flatMap(pieces)
    return all.count < Self.context ? [Self.start] + all : Array(all.suffix(Self.context))
  }

  /// The log-probability of every piece after `before` and the part of the
  /// current word already spelled, given what is typed of that word.
  func scores(after before: [Int], part: [Int], typed: [Int32]) -> [Float] {
    let seen = (before + part).suffix(Self.context)
    var row = seen.map(Int32.init)
    row += [Int32](repeating: 0, count: Self.context - row.count)
    let from = max(0, seen.count - 1 - part.count)
    let asked = row + [Int32(typed.isEmpty ? 0 : from)] + typed
    if let answered = answers.withLock({ $0.values[asked] }) {
      return answered
    }
    let scores: [Float] = runner.withLock { r in
      let idsPtr = r.ids.dataPointer.assumingMemoryBound(to: Int32.self)
      for i in 0..<Self.context { idsPtr[i] = row[i] }
      let lettersPtr = r.letters.dataPointer.assumingMemoryBound(to: Int32.self)
      memset(lettersPtr, 0, Self.context * Self.letters * MemoryLayout<Int32>.stride)
      if !typed.isEmpty {
        for position in from..<seen.count {
          let base = position * Self.letters
          for (offset, code) in typed.enumerated() { lettersPtr[base + offset] = code }
        }
      }
      r.last.dataPointer.assumingMemoryBound(to: Int32.self)[0] = Int32(seen.count - 1)
      guard
        let output = try? r.model.prediction(from: r.features).featureValue(for: "scores")?.multiArrayValue
      else {
        return []
      }
      return MLShapedArray<Float>(converting: output).scalars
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
