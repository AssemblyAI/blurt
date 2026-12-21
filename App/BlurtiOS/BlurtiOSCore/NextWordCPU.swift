import CoreML
import Foundation
import Synchronization

/// The bundled next-word model, a four-layer causal Transformer compiled for
/// Core ML and run on the CPU. Keep one instance alive.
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

  private static let context = 12

  private let vocab: [String]
  private let ids: [String: Int]
  /// Core ML's model is not Sendable, so one prediction runs at a time.
  private let model: Mutex<MLModel>

  init(folder: URL) throws {
    let words = try String(contentsOf: folder.appending(path: "words.txt"), encoding: .utf8)
      .split(separator: "\n").map(String.init)
    guard words.count == 16_384, words.first == "<unk>", Set(words).count == words.count else {
      throw CocoaError(.fileReadCorruptFile)
    }
    vocab = words
    ids = Dictionary(uniqueKeysWithValues: words.enumerated().map { ($1, $0) })
    let configuration = MLModelConfiguration()
    configuration.computeUnits = .cpuOnly
    let loaded = try MLModel(contentsOf: folder.appending(path: "nextword.mlmodelc"), configuration: configuration)
    // A model from another generation has the same vocabulary but other shapes.
    let description = loaded.modelDescription
    func shape(_ feature: MLFeatureDescription?) -> [Int] {
      feature?.multiArrayConstraint?.shape.map(\.intValue) ?? []
    }
    guard shape(description.inputDescriptionsByName["ids"]) == [1, Self.context],
      shape(description.inputDescriptionsByName["last"]) == [1],
      shape(description.outputDescriptionsByName["scores"]) == [1, 16_384]
    else {
      throw CocoaError(.fileReadCorruptFile)
    }
    model = Mutex(loaded)
  }

  private func tokens(in context: String) -> [Int] {
    // Only plain English letters and spaces can skip redaction and word matching.
    if context.utf8.allSatisfy({ $0 == 32 || (65...90).contains($0) || (97...122).contains($0) }) {
      return context.lowercased().split(separator: " ").suffix(Self.context).map { ids[String($0)] ?? 0 }
    }
    return Self.tokenPatterns.withLock { patterns in
      context
        .lowercased()
        .replacingOccurrences(of: "’", with: "'")
        .replacing(patterns.excluded, with: " ")
        .matches(of: patterns.englishWord)
        .suffix(Self.context)
        .map { ids[String($0.output)] ?? 0 }
    }
  }

  /// One score for each word of the vocabulary. The model reads a fixed
  /// twelve positions; those after the last word do not reach its output.
  private func scores(after tokens: [Int]) -> [Float] {
    let padded = tokens.map(Int32.init) + [Int32](repeating: 0, count: Self.context - tokens.count)
    // Everything Core ML touches is made inside the lock, so nothing unsendable crosses it.
    return model.withLock { model in
      let row = MLMultiArray(MLShapedArray(scalars: padded, shape: [1, Self.context]))
      let last = MLMultiArray(MLShapedArray(scalars: [Int32(tokens.count - 1)], shape: [1]))
      guard let features = try? MLDictionaryFeatureProvider(dictionary: ["ids": row, "last": last]),
        let output = try? model.prediction(from: features).featureValue(for: "scores")?.multiArrayValue
      else {
        return []
      }
      return MLShapedArray<Float>(converting: output).scalars
    }
  }

  func predict(_ context: String) -> Prediction? {
    let tokens = tokens(in: context)
    if tokens.isEmpty {
      return nil
    }
    var scores = scores(after: tokens)
    guard scores.count == vocab.count else {
      return nil
    }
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
