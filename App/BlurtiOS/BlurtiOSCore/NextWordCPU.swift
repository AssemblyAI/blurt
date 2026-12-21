import Accelerate
import Foundation
import Synchronization

/// A standalone reader for the packed Blurt GRU. No MLX runtime or GPU is required.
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
  private let embedding, wx, wh, recurrentBias, bhn, projection, bias, gamma, beta: [Float]

  init(folder: URL) throws {
    let words = try String(contentsOf: folder.appending(path: "words.txt"), encoding: .utf8)
      .split(separator: "\n").map(String.init)
    guard words.count == 16_384, words.first == "<unk>", Set(words).count == words.count else {
      throw CocoaError(.fileReadCorruptFile)
    }
    vocab = words
    ids = Dictionary(uniqueKeysWithValues: words.enumerated().map { ($1, $0) })
    let file = try PackedGRU(folder.appending(path: "nextword.safetensors"))
    embedding = try file.vocabulary()
    wx = try file.matrix("recurrent.Wx", 1_152, 128)
    wh = try file.matrix("recurrent.Wh", 1_152, 384)
    recurrentBias = try file.vector("recurrent.b", 1_152)
    bhn = try file.vector("recurrent.bhn", 384)
    projection = try file.matrix("projection.weight", 128, 384)
    bias = try file.vector("projection.bias", 128)
    gamma = try file.vector("normalization.weight", 128)
    beta = try file.vector("normalization.bias", 128)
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

  func predict(_ context: String) -> Prediction? {
    let tokens = tokens(in: context)
    if tokens.isEmpty {
      return nil
    }
    var hidden = [Float](repeating: 0, count: 384)
    var input = [Float](repeating: 0, count: 1_152)
    var rec = [Float](repeating: 0, count: 1_152)
    var gates = [Float](repeating: 0, count: 768)
    var proposal = [Float](repeating: 0, count: 384)
    var expGate = gates
    var tanhState = proposal
    var gateCount: Int32 = 768
    var stateCount: Int32 = 384
    for (index, id) in tokens.enumerated() {
      embedding.withUnsafeBufferPointer { table in
        guard let address = table.baseAddress else {
          return
        }
        cblas_sgemv(CblasRowMajor, CblasNoTrans, 1_152, 128, 1, wx, 128, address + 128 * id, 1, 0, &input, 1)
      }
      if index > 0 {
        cblas_sgemv(CblasRowMajor, CblasNoTrans, 1_152, 384, 1, wh, 384, hidden, 1, 0, &rec, 1)
      }
      for i in 0..<768 { gates[i] = -(input[i] + recurrentBias[i] + rec[i]) }
      vvexpf(&expGate, gates, &gateCount)
      for i in 0..<384 {
        proposal[i] = input[768 + i] + recurrentBias[768 + i] + (rec[768 + i] + bhn[i]) / (1 + expGate[i])
      }
      vvtanhf(&tanhState, proposal, &stateCount)
      for i in 0..<384 {
        let z = 1 / (1 + expGate[384 + i])
        hidden[i] = (1 - z) * tanhState[i] + z * hidden[i]
      }
    }
    return prediction(hidden)
  }

  private func prediction(_ hidden: [Float]) -> Prediction {
    var feature = bias
    cblas_sgemv(CblasRowMajor, CblasNoTrans, 128, 384, 1, projection, 384, hidden, 1, 1, &feature, 1)
    let mean = feature.reduce(0, +) / 128
    let variance = feature.reduce(Float(0)) { $0 + ($1 - mean) * ($1 - mean) } / 128
    let inv = 1 / sqrt(variance + 1e-5)
    for i in 0..<128 { feature[i] = (feature[i] - mean) * inv * gamma[i] + beta[i] }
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
