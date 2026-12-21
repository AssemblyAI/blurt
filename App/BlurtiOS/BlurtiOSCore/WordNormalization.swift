/// Pre-normalization for each sublayer and the vocabulary projection.
nonisolated struct WordNormalization: Sendable {
  private let weight, bias: [Float]
  private let width: Int

  init(_ file: PackedTransformer, key: String, width: Int = 128) throws {
    self.width = width
    weight = try file.vector(key + ".weight", width)
    bias = try file.vector(key + ".bias", width)
  }

  func normalized(_ x: [Float]) -> [Float] {
    var result = [Float](repeating: 0, count: x.count)
    for offset in stride(from: 0, to: x.count, by: width) {
      let row = x[offset..<(offset + width)]
      let mean = row.reduce(0, +) / Float(width)
      let variance = row.reduce(Float(0)) { $0 + ($1 - mean) * ($1 - mean) } / Float(width)
      let inv = 1 / (variance + 1e-5).squareRoot()
      for i in 0..<width {
        result[offset + i] = (x[offset + i] - mean) * inv * weight[i] + bias[i]
      }
    }
    return result
  }
}
