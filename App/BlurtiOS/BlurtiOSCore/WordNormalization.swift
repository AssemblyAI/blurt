import Foundation

/// Pre-normalization for each sublayer and the vocabulary projection.
nonisolated struct WordNormalization: Sendable {
  private let weight, bias: [Float]

  init(_ file: PackedTransformer, key: String) throws {
    weight = try file.vector(key + ".weight", 128)
    bias = try file.vector(key + ".bias", 128)
  }

  func normalized(_ x: [Float]) -> [Float] {
    var result = [Float](repeating: 0, count: x.count)
    for offset in stride(from: 0, to: x.count, by: 128) {
      let row = x[offset..<(offset + 128)]
      let mean = row.reduce(0, +) / 128
      let variance = row.reduce(Float(0)) { $0 + ($1 - mean) * ($1 - mean) } / 128
      let inv = 1 / sqrt(variance + 1e-5)
      for i in 0..<128 {
        result[offset + i] = (x[offset + i] - mean) * inv * weight[i] + bias[i]
      }
    }
    return result
  }
}
