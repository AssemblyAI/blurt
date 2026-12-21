import Accelerate
import Foundation

/// A bidirectional Transformer over one feature token and 12 word positions.
/// The shared vocabulary stays in NextWordCPU. No state survives a prediction.
nonisolated struct EditVerifier: Sendable {
  // Development cutoffs. Use the higher threshold for recognized words
  // to favor preserving valid spellings (278 of 294 on development data).
  static let boundaryThreshold: Float = 0.30
  static let revisitThreshold: Float = 3.35

  private let layers: [AttentionBlock]
  private let positions, dense, readout: [Float]
  private let bias: Float
  private let norm: WordNormalization

  init(folder: URL) throws {
    let file = try PackedTransformer(folder.appending(path: "edit.safetensors"), causal: false)
    positions = try file.vector("position", 13 * 128)
    dense = try file.vector("dense.weight", 128 * 23)
    layers = try (0..<4).map { try AttentionBlock(file, index: $0) }
    norm = try WordNormalization(file, key: "readout.0")
    readout = try file.vector("readout.1.weight", 128)
    bias = try file.vector("readout.1.bias", 1)[0]
  }

  static func accepts(_ logit: Float, misspelled: Bool, candidate: String, word: String) -> Bool {
    let apostrophe = candidate.filter { $0 != "'" && $0 != "’" }.lowercased() == word.lowercased()
    return logit >= (misspelled || apostrophe ? boundaryThreshold : revisitThreshold)
  }

  func score(tokens: [Int], features: [Float], embedding: [Float]) -> Float {
    precondition(tokens.count == 12 && features.count == 23)
    var state = positions
    cblas_sgemv(CblasRowMajor, CblasNoTrans, 128, 23, 1, dense, 23, features, 1, 1, &state, 1)
    for (index, token) in tokens.enumerated() where token != 0 {
      let start = (index + 1) * 128
      for i in 0..<128 { state[start + i] += 4 * embedding[token * 128 + i] }
    }
    for layer in layers { layer.apply(to: &state, rows: 13) }
    let pooled = norm.normalized(Array(state.prefix(128)))
    return bias + cblas_sdot(128, pooled, 1, readout, 1)
  }
}
