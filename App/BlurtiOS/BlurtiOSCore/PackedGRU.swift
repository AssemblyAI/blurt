import Foundation

/// Validates each range and shape before expanding the packed matrices.
nonisolated struct PackedGRU {
  private static var invalid: CocoaError { CocoaError(.fileReadCorruptFile) }

  private let bytes: Data
  private let entries: [String: Any]
  private let offset: Int
  private let bits, wordBits, wordGroup, head, tailBits: Int

  init(_ url: URL) throws {
    bytes = try Data(contentsOf: url, options: .mappedIfSafe)
    guard bytes.count >= 8 else { throw Self.invalid }
    let length = bytes.withUnsafeBytes { $0.loadUnaligned(as: UInt64.self) }
    guard length <= 65_536, length <= bytes.count - 8 else { throw Self.invalid }
    offset = 8 + Int(length)
    guard let table = try JSONSerialization.jsonObject(with: bytes[8..<offset]) as? [String: Any],
      let meta = table["__metadata__"] as? [String: String],
      meta["context"] == "12", let n = Int(meta["bits"] ?? ""),
      let m = Int(meta["embedding_bits"] ?? String(n)),
      let g = Int(meta["embedding_group"] ?? "64"),
      let count = Int(meta["head"] ?? "16384"), (1...16_384).contains(count),
      let tail = Int(meta["tail_bits"] ?? (count == 16_384 ? "3" : "")), [2, 3, 4].contains(tail),
      [3, 4, 5, 6, 8].contains(n), [3, 4, 5, 6, 8].contains(m), [32, 64, 128].contains(g)
    else { throw Self.invalid }
    head = count
    tailBits = tail
    bits = n
    wordBits = m
    wordGroup = g
    entries = table
  }

  private func start(_ key: String, _ type: String, _ shape: [Int]) throws -> Int {
    let size = shape.reduce(1, *) * (type == "F16" ? 2 : 4)
    guard let info = entries[key] as? [String: Any], info["dtype"] as? String == type,
      info["shape"] as? [Int] == shape, let range = info["data_offsets"] as? [Int],
      range.count == 2, range[0] >= 0, range[1] <= bytes.count - offset,
      range[1] >= range[0], range[1] - range[0] == size
    else { throw Self.invalid }
    return offset + range[0]
  }

  private func floats(_ key: String, _ shape: [Int]) throws -> [Float] {
    let i = try start(key, "F16", shape)
    let n = shape.reduce(1, *)
    return bytes.withUnsafeBytes { raw in
      (0..<n).map { Float(raw.loadUnaligned(fromByteOffset: i + $0 * 2, as: Float16.self)) }
    }
  }

  func vector(_ key: String, _ n: Int) throws -> [Float] { try floats(key, [n]) }

  func vocabulary() throws -> [Float] {
    var table = [Float](repeating: 0, count: 16_384 * 128)
    try expand("embedding.weight", head, 128, shared: true, into: &table)
    if head < 16_384 {
      try expand("embedding.tail", 16_384 - head, 128, shared: true, into: &table, offset: head * 128)
    }
    return table
  }

  func matrix(_ key: String, _ rows: Int, _ cols: Int) throws -> [Float] {
    var matrix = [Float](repeating: 0, count: rows * cols)
    try expand(key, rows, cols, shared: false, into: &matrix)
    return matrix
  }

  private func expand(
    _ key: String,
    _ rows: Int,
    _ cols: Int,
    shared: Bool,
    into out: inout [Float],
    offset: Int = 0
  ) throws {
    let width = (key == "embedding.tail") ? tailBits : (shared ? wordBits : bits)
    let group = shared ? wordGroup : 64
    let at = try start(key, "U32", [rows, cols * width / 32])
    let scales = try floats(key + ".scales", [rows, cols / group])
    let biases = try floats(key + ".biases", [rows, cols / group])
    let mask = (1 << width) - 1
    bytes.withUnsafeBytes { raw in
      for j in scales.indices {
        var index = j * group
        var byte = at + index * width / 8
        var pool = 0
        var available = 0
        let scale = scales[j]
        let bias = biases[j]
        for _ in 0..<group {
          if available < width {
            pool |= Int(raw[byte]) << available
            available += 8
            byte += 1
          }
          // Mirror MLX's two FP16 operations for expanded matrices.
          let product = Float(pool & mask) * scale
          out[offset + index] = shared ? product + bias : Float(Float16(product) + Float16(bias))
          index += 1
          pool >>= width
          available -= width
        }
      }
    }
  }
}
