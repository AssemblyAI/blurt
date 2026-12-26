#if os(macOS)
  import Foundation
  import Synchronization
  import os

  /// Writes 16-bit mono PCM to a WAV file as it arrives: a header with the
  /// sizes left at zero, the samples appended, the sizes filled in by `finish`.
  /// Locked, because the speaker's task appends while a cancel may finish.
  final class WAVWriter: Sendable {
    private struct State {
      var handle: FileHandle?
      var bytes = 0
      /// Set by `seal`: the file takes no more audio, though it is still open.
      var sealed = false

      /// A partial clip is unusable. Release its handle and have finish()
      /// report zero on every call so the speaker discards it.
      mutating func invalidate() {
        handle = nil
        bytes = 0
        HostIdentity.current.logger("ReadAloud").error("Could not save read-aloud audio.")
      }
    }

    /// The length of `header`: where the audio starts.
    private static let headerBytes = 44

    let url: URL
    private let sampleRate: Int
    private let state: Mutex<State>

    init(
      url: URL, sampleRate: Int, open: (URL) throws -> FileHandle = { try FileHandle(forWritingTo: $0) }
    ) throws {
      self.url = url
      self.sampleRate = sampleRate
      try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
      // `.withoutOverwriting`: a clip never truncates another's audio.
      try Self.header(sampleRate: sampleRate, dataBytes: 0).write(to: url, options: .withoutOverwriting)
      do {
        let handle = try open(url)
        try handle.seekToEnd()
        state = Mutex(State(handle: handle))
      } catch {
        do {
          try FileManager.default.removeItem(at: url)
        } catch {
          HostIdentity.current.logger("ReadAloud").error("Could not clean up partial WAV file.")
        }
        throw error
      }
    }

    /// The 44-byte canonical WAV header for 16-bit mono PCM.
    static func header(sampleRate: Int, dataBytes: Int) -> Data {
      let clampedBytes = min(max(0, dataBytes), Int(UInt32.max) - 36)
      var header = Data("RIFF".utf8)
      header += littleEndian(UInt32(36 + clampedBytes))
      header += Data("WAVEfmt ".utf8)
      header += littleEndian(UInt32(16))  // fmt chunk size
      header += littleEndian(UInt16(1))  // PCM
      header += littleEndian(UInt16(1))  // mono
      header += littleEndian(UInt32(sampleRate))
      header += littleEndian(UInt32(sampleRate * 2))  // byte rate
      header += littleEndian(UInt16(2))  // block align
      header += littleEndian(UInt16(16))  // bits per sample
      header += Data("data".utf8)
      header += littleEndian(UInt32(clampedBytes))
      return header
    }

    private static func littleEndian<Value: FixedWidthInteger>(_ value: Value) -> Data {
      Data(stride(from: 0, to: Value.bitWidth, by: 8).map { UInt8(truncatingIfNeeded: value >> $0) })
    }

    func append(_ pcm: Data) {
      state.withLock { state in
        guard let handle = state.handle, !state.sealed else {
          return
        }
        do {
          try handle.write(contentsOf: pcm)
          state.bytes += pcm.count
        } catch {
          state.invalidate()
        }
      }
    }

    /// Ends the audio `seconds` before what has been appended — the part a
    /// stopped read had queued but not yet played — and takes no more. Whole
    /// samples only. Idempotent: only the first call trims.
    func seal(droppingLastSeconds seconds: Double) {
      state.withLock { state in
        guard let handle = state.handle, !state.sealed else {
          return
        }
        state.sealed = true
        let maxSamples = state.bytes / 2
        let dropped: Int
        if seconds.isFinite, seconds > 0, sampleRate > 0 {  // mutate-ok: zero drops nothing
          let maxSeconds = Double(maxSamples) / Double(sampleRate)
          let samples = seconds >= maxSeconds ? maxSamples : min(maxSamples, Int(seconds * Double(sampleRate)))
          dropped = samples * 2
        } else {
          dropped = 0
        }
        guard dropped > 0 else {  // mutate-ok: trimming zero bytes leaves the WAV data and sizes unchanged
          return
        }
        do {
          try handle.truncate(atOffset: UInt64(Self.headerBytes + state.bytes - dropped))
          state.bytes -= dropped
        } catch {
          state.invalidate()
        }
      }
    }

    /// Fills in the sizes and closes the file; returns the audio's byte count.
    /// Idempotent.
    @discardableResult
    func finish() -> Int {
      state.withLock { state in
        guard let handle = state.handle else {
          return state.bytes
        }
        state.handle = nil
        do {
          try handle.seek(toOffset: 0)
          try handle.write(contentsOf: Self.header(sampleRate: sampleRate, dataBytes: state.bytes))
          try handle.close()
        } catch {
          state.invalidate()
        }
        return state.bytes
      }
    }
  }
#endif
