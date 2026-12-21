import Foundation

/// Validates each range and shape before expanding the packed matrices.
nonisolated struct PackedTransformer {
  private static var invalid: CocoaError { CocoaError(.fileReadCorruptFile) }

  private let bytes: Data
  private let entries: [String: Any]
  private let offset: Int

  let causal: Bool
  /// Channels inside the blocks. Word vectors always have 128.
  let width: Int

  init(_ url: URL, causal: Bool = true) throws {
    self.causal = causal
    bytes = try Data(contentsOf: url, options: .mappedIfSafe)
    guard bytes.count >= 8 else { throw Self.invalid }
    let length = bytes.withUnsafeBytes { $0.loadUnaligned(as: UInt64.self) }
    guard length <= 65_536, length <= bytes.count - 8 else { throw Self.invalid }
    offset = 8 + Int(length)
    guard let table = try JSONSerialization.jsonObject(with: bytes[8..<offset]) as? [String: Any],
      let meta = table["__metadata__"] as? [String: String],
      meta["architecture"] == (causal ? "blurt-causal-v2" : "blurt-edit-v4"),
      meta["context"] == (causal ? "12" : "13"), meta["bits"] == "5",
      !causal || (meta["embedding_bits"] == "6" && meta["tail_bits"] == "3"),
      let blocks = causal ? meta["width"].flatMap(Int.init) : 128,
      (128...512).contains(blocks), blocks.isMultiple(of: 64)
    else { throw Self.invalid }
    width = blocks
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
    try expand("embedding.weight", 2_048, 128, width: 6, into: &table)
    try expand("embedding.tail", 14_336, 128, width: 3, into: &table, offset: 2_048 * 128)
    return table
  }

  func matrix(_ key: String, _ rows: Int, _ cols: Int) throws -> [Float] {
    var matrix = [Float](repeating: 0, count: rows * cols)
    try expand(key, rows, cols, width: 5, into: &matrix)
    return matrix
  }

  private func expand(
    _ key: String,
    _ rows: Int,
    _ cols: Int,
    width: Int,
    into out: inout [Float],
    offset: Int = 0
  ) throws {
    let group = 64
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
          out[offset + index] = Float(pool & mask) * scale + bias
          index += 1
          pool >>= width
          available -= width
        }
      }
    }
  }
}
