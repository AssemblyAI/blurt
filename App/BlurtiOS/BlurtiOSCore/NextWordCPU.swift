import Accelerate
import Foundation
import Synchronization

/// A four-layer causal Transformer over 128-channel word vectors, which two
/// projections map to and from wider blocks. Each token attends to itself and preceding tokens.
/// Keep one instance alive. Each call uses its own temporary state.
nonisolated final class NextWordCPU: Sendable {
  /// Keep one distribution for the word in progress. The dictionary shares
  /// its storage with the reader, and the scores contain no input text.
  struct Prediction {
    let words: [String]
    let ids: [String: Int]
    let scores: [Float]
    let peak: Float

    /// Log probability relative to the best word, without a softmax.
    func score(_ word: String) -> Float? {
      guard let id = ids[word], id != 0 else {
        return nil
      }
      return scores[id] - peak
    }
  }

  /// The extension is the sole owner of the model. Load and expand it once on a worker.
  static let bundled: NextWordCPU? = {
    guard let folder = Bundle.main.resourceURL?.appending(path: "NextWord") else {
      return nil
    }
    return try? NextWordCPU(folder: folder)
  }()

  // Reuse both patterns across predictions. Regex itself is not Sendable.
  private static let tokenPatterns = Mutex(
    (
      excluded: /\S*(?:@|https?:|www\.|\d)\S*|<[^>]*>/,
      englishWord: /[a-z]+(?:'[a-z]+)*/
    )
  )

  private let vocab: [String]
  private let ids: [String: Int]
  private let embedding, enter, leave: [Float]
  private let width: Int
  private let layers: [AttentionBlock]
  private let norm: WordNormalization
  private let verifier: EditVerifier?

  init(folder: URL) throws {
    let words = try String(contentsOf: folder.appending(path: "words.txt"), encoding: .utf8)
      .split(separator: "\n").map(String.init)
    guard words.count == 16_384, words.first == "<unk>", Set(words).count == words.count else {
      throw CocoaError(.fileReadCorruptFile)
    }
    vocab = words
    ids = Dictionary(uniqueKeysWithValues: words.enumerated().map { ($1, $0) })
    let file = try PackedTransformer(folder.appending(path: "nextword.safetensors"))
    embedding = try file.vocabulary()
    layers = try (0..<4).map { try AttentionBlock(file, index: $0) }
    width = file.width
    enter = try file.matrix("enter.weight", width, 128)
    leave = try file.matrix("out.weight", 128, width)
    norm = try WordNormalization(file, key: "norm", width: width)
    // Training scores the base model before the verifier exists. A missing
    // verifier must never enable an automatic spelling edit.
    let hasVerifier = FileManager.default.fileExists(atPath: folder.appending(path: "edit.safetensors").path)
    verifier = hasVerifier ? try EditVerifier(folder: folder) : nil
  }

  private func tokens(in context: String) -> [Int] {
    // Only plain English letters and spaces can skip redaction and word matching.
    if context.utf8.allSatisfy({ $0 == 32 || (65...90).contains($0) || (97...122).contains($0) }) {
      return context.lowercased().split(separator: " ").suffix(12).map { ids[String($0)] ?? 0 }
    }
    return Self.tokenPatterns.withLock { patterns in
      context
        .lowercased()
        .replacingOccurrences(of: "’", with: "'")
        .replacing(patterns.excluded, with: " ")
        .matches(of: patterns.englishWord)
        .suffix(12)
        .map { ids[String($0.output)] ?? 0 }
    }
  }

  /// The prediction must describe the prefix before the proposed edit.
  /// A missing prediction is valid at the beginning of a field.
  func editScore(
    after context: String, typed: String, proposed: String, following: String, prediction: Prediction?
  ) -> Float {
    guard let verifier else {
      return -.infinity
    }
    let left = Array(tokens(in: context).suffix(4))
    let right = Array(tokens(in: following).prefix(2))
    let source = EditFeatures(typed, ids: ids)
    let target = EditFeatures(proposed, ids: ids)
    let inputs = [Int](repeating: 0, count: 4 - left.count) + left + source.tokens + target.tokens
    let suffix = right + [Int](repeating: 0, count: 2 - right.count)
    let features = source.compared(to: target, prediction: prediction, hasRight: !right.isEmpty)
    return verifier.score(tokens: inputs + suffix, features: features, embedding: embedding)
  }

  func predict(_ context: String) -> Prediction? {
    let tokens = tokens(in: context)
    if tokens.isEmpty {
      return nil
    }
    // The input and output tables share weights, with an input scale of four.
    var vectors = [Float]()
    vectors.reserveCapacity(tokens.count * 128)
    for id in tokens {
      vectors.append(contentsOf: embedding[(id * 128)..<(id * 128 + 128)])
    }
    let rows = Int32(tokens.count)
    let size = Int32(width)
    var state = [Float](repeating: 0, count: tokens.count * width)
    cblas_sgemm(CblasRowMajor, CblasNoTrans, CblasTrans, rows, size, 128, 4, vectors, 128, enter, 128, 0, &state, size)
    for layer in layers {
      layer.apply(to: &state, rows: tokens.count)
    }
    var feature = [Float](repeating: 0, count: 128)
    let last = norm.normalized(Array(state.suffix(width)))
    cblas_sgemv(CblasRowMajor, CblasNoTrans, 128, size, 1, leave, size, last, 1, 0, &feature, 1)
    var scores = [Float](repeating: 0, count: 16_384)
    cblas_sgemv(CblasRowMajor, CblasNoTrans, 16_384, 128, 1, embedding, 128, feature, 1, 0, &scores, 1)
    // Skip unknown ID zero and keep a stable top three without sorting the vocabulary.
    scores[0] = -.infinity
    var a = 0
    var b = 0
    var c = 0
    for i in 1..<scores.count where scores[i] > scores[c] {
      if scores[i] > scores[a] {
        (a, b, c) = (i, a, b)
      } else if scores[i] > scores[b] {
        (b, c) = (i, b)
      } else {
        c = i
      }
    }
    return Prediction(words: [vocab[a], vocab[b], vocab[c]], ids: ids, scores: scores, peak: scores[a])
  }
}
