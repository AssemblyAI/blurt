import Accelerate

/// Four heads of 32 channels. Prediction masks later positions and adds
/// a learned distance bias. Verification can see both sides of an edit.
nonisolated struct AttentionBlock: Sendable {
  private let first, second: WordNormalization
  private let qkv, mix, relative, up, down: [Float]

  init(_ file: PackedTransformer, index: Int) throws {
    let key = "blocks.\(index)."
    first = try WordNormalization(file, key: key + "ln1")
    second = try WordNormalization(file, key: key + "ln2")
    qkv = try file.matrix(key + "qkv.weight", 384, 128)
    mix = try file.matrix(key + "mix.weight", 128, 128)
    relative = file.causal ? try file.vector(key + "relative", 48) : []
    up = try file.matrix(key + "up.weight", 384, 128)
    down = try file.matrix(key + "down.weight", 128, 384)
  }

  func apply(to x: inout [Float], rows: Int) {
    let n = Int32(rows)
    var wide = [Float](repeating: 0, count: rows * 384)
    cblas_sgemm(
      CblasRowMajor, CblasNoTrans, CblasTrans, n, 384, 128, 1, first.normalized(x), 128, qkv, 128, 0, &wide, 384
    )
    let context = attention(wide, rows: rows)
    cblas_sgemm(CblasRowMajor, CblasNoTrans, CblasTrans, n, 128, 128, 1, context, 128, mix, 128, 1, &x, 128)
    cblas_sgemm(
      CblasRowMajor, CblasNoTrans, CblasTrans, n, 384, 128, 1, second.normalized(x), 128, up, 128, 0, &wide, 384
    )
    vDSP_vthr(wide, 1, [0], &wide, 1, vDSP_Length(wide.count))
    cblas_sgemm(CblasRowMajor, CblasNoTrans, CblasTrans, n, 128, 384, 1, wide, 384, down, 384, 1, &x, 128)
  }

  private func attention(_ values: [Float], rows: Int) -> [Float] {
    // For one token softmax is exactly one, so use V directly.
    if rows == 1 {
      return Array(values.suffix(128))
    }
    let n = Int32(rows)
    let scale: Float = 1 / sqrt(32)
    var output = [Float](repeating: 0, count: rows * 128)
    var weights = [Float](repeating: 0, count: rows * rows)
    values.withUnsafeBufferPointer { source in
      output.withUnsafeMutableBufferPointer { target in
        guard let packed = source.baseAddress, let result = target.baseAddress else {
          return
        }
        for head in 0..<4 {
          // Q, K and V are adjacent 128-channel segments of each row.
          let query = packed + head * 32
          let value = query + 256
          let context = result + head * 32
          cblas_sgemm(
            CblasRowMajor, CblasNoTrans, CblasTrans, n, n, 32, scale, query, 384, query + 128, 384, 0, &weights, n
          )
          softmax(&weights, head: head, rows: rows)
          cblas_sgemm(
            CblasRowMajor, CblasNoTrans, CblasNoTrans, n, 32, n, 1, weights, n, value, 384, 0, context, 128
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
