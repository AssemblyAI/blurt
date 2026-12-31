import Accelerate
import Foundation

/// The loudness of PCM16 LE mono audio on the mic meter's 0...1 scale
/// (`MicCapture.linearLevel`), so the pill's meter reads a voice playing back
/// the way it reads one being recorded.
enum PCMLevel: Sendable {
  /// One level per `windowFrames`-frame window of `pcm`, the last window
  /// possibly short. An odd trailing byte is ignored. Samples are copied into
  /// an aligned `[Int16]` buffer before passing to `vDSP`: URLSession's blocks,
  /// a chunk with a carried byte prepended, and a `Data` slice needn't start on
  /// an `Int16` boundary.
  static func levels(of pcm: Data, windowFrames: Int) -> [Float] {
    let frames = pcm.count / 2
    guard frames > 0, windowFrames > 0 else {  // mutate-ok: no frames strides nothing
      return []
    }
    let samples = unsafe [Int16](unsafeUninitializedCapacity: frames) { buffer, initializedCount in
      unsafe pcm.copyBytes(
        to: buffer, from: pcm.startIndex..<(pcm.startIndex + frames * MemoryLayout<Int16>.stride)
      )
      initializedCount = frames
    }
    let scale = Float(Int16.max)
    return stride(from: 0, to: frames, by: windowFrames).map { start in
      let end = min(start + windowFrames, frames)
      let floats = vDSP.integerToFloatingPoint(samples[start..<end], floatingPointType: Float.self)
      let rms = vDSP.rootMeanSquare(floats) / scale
      return MicCapture.linearLevel(fromPowerDB: 20 * log10(rms))
    }
  }
}
