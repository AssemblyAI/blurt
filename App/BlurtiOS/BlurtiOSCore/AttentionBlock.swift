import Accelerate

/// Heads of 32 channels each. Prediction masks later positions and adds
/// a learned distance bias. Verification can see both sides of an edit.
nonisolated struct AttentionBlock: Sendable {
  private let first, second: WordNormalization
  private let qkv, mix, relative, up, down: [Float]
  private let size, triple: Int32

  init(_ file: PackedTransformer, index: Int) throws {
    let key = "blocks.\(index)."
    let width = file.width
    size = Int32(width)
    triple = Int32(3 * width)
    first = try WordNormalization(file, key: key + "ln1", width: width)
    second = try WordNormalization(file, key: key + "ln2", width: width)
    qkv = try file.matrix(key + "qkv.weight", 3 * width, width)
    mix = try file.matrix(key + "mix.weight", width, width)
    relative = file.causal ? try file.vector(key + "relative", width / 32 * 12) : []
    up = try file.matrix(key + "up.weight", 3 * width, width)
    down = try file.matrix(key + "down.weight", width, 3 * width)
  }

  func apply(to x: inout [Float], rows: Int) {
    let n = Int32(rows)
    var wide = [Float](repeating: 0, count: rows * Int(triple))
    let input = first.normalized(x)
    cblas_sgemm(
      CblasRowMajor, CblasNoTrans, CblasTrans, n, triple, size, 1, input, size, qkv, size, 0, &wide, triple
    )
    let context = attention(wide, rows: rows)
    cblas_sgemm(CblasRowMajor, CblasNoTrans, CblasTrans, n, size, size, 1, context, size, mix, size, 1, &x, size)
    let hidden = second.normalized(x)
    cblas_sgemm(
      CblasRowMajor, CblasNoTrans, CblasTrans, n, triple, size, 1, hidden, size, up, size, 0, &wide, triple
    )
    vDSP_vthr(wide, 1, [0], &wide, 1, vDSP_Length(wide.count))
    cblas_sgemm(CblasRowMajor, CblasNoTrans, CblasTrans, n, size, triple, 1, wide, triple, down, triple, 1, &x, size)
  }

  private func attention(_ values: [Float], rows: Int) -> [Float] {
    let width = Int(size)
    // For one token softmax is exactly one, so use V directly.
    if rows == 1 {
      return Array(values.suffix(width))
    }
    let n = Int32(rows)
    let scale: Float = 1 / sqrt(32)
    var output = [Float](repeating: 0, count: rows * width)
    var weights = [Float](repeating: 0, count: rows * rows)
    values.withUnsafeBufferPointer { source in
      output.withUnsafeMutableBufferPointer { target in
        guard let packed = source.baseAddress, let result = target.baseAddress else {
          return
        }
        for head in 0..<(width / 32) {
          // Q, K and V are adjacent segments of each row, one width each.
          let query = packed + head * 32
          let key = query + width
          let value = key + width
          let context = result + head * 32
          cblas_sgemm(
            CblasRowMajor, CblasNoTrans, CblasTrans, n, n, 32, scale, query, triple, key, triple, 0, &weights, n
          )
          softmax(&weights, head: head, rows: rows)
          cblas_sgemm(
            CblasRowMajor, CblasNoTrans, CblasNoTrans, n, 32, n, 1, weights, n, value, triple, 0, context, size
          )
        }
      }
    }
    return output
  }

  private func softmax(_ weights: inout [Float], head: Int, rows: Int) {
    for row in 0..<rows {
      let start = row * rows
      let end = relative.isEmpty ? rows : row + 1
      var peak = -Float.infinity
      for column in 0..<end {
        if !relative.isEmpty { weights[start + column] += relative[head * 12 + row - column] }
        peak = max(peak, weights[start + column])
      }
      var sum: Float = 0
      for column in 0..<end {
        let value = exp(weights[start + column] - peak)
        weights[start + column] = value
        sum += value
      }
      for column in 0..<rows {
        weights[start + column] = column < end ? weights[start + column] / sum : 0
      }
    }
  }
}
