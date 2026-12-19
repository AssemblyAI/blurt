#if os(macOS)
  import Foundation
  import Synchronization

  @testable import BlurtEngine

  /// Record's capture with no hardware: `start` writes an empty file where the
  /// recording would go and keeps `onPCM`, so a test can feed audio
  /// (`feed(_:)`) and see the file a discard deletes. `failsToStart` and
  /// `failsToResume` take the error paths.
  final class StubRecordingCapture: RecordingCapture, Sendable {
    private struct State {
      var onPCM: (@Sendable (Data) -> Void)?
      var calls: [String] = []
    }

    let failsToStart: Bool
    let failsToResume: Bool
    private let state = Mutex(State())

    /// Every call made, in order: `start`, `pause`, `resume`, `stop`.
    var calls: [String] { state.withLock(\.calls) }

    let fileWriteFailed: Bool

    init(failsToStart: Bool = false, failsToResume: Bool = false, fileWriteFailed: Bool = false) {
      self.fileWriteFailed = fileWriteFailed
      self.failsToStart = failsToStart
      self.failsToResume = failsToResume
    }

    func start(to url: URL, onPCM: @escaping @Sendable (Data) -> Void) throws {
      state.withLock { $0.calls.append("start") }
      if failsToStart { throw CocoaError(.fileWriteNoPermission) }
      try Data().write(to: url)
      state.withLock { $0.onPCM = onPCM }
    }

    func pause() { state.withLock { $0.calls.append("pause") } }

    func resume() throws {
      state.withLock { $0.calls.append("resume") }
      if failsToResume { throw CocoaError(.fileReadUnknown) }
    }

    func stop() {
      state.withLock { state in
        state.calls.append("stop")
        state.onPCM = nil
      }
    }

    /// Hands `pcm` on as the recorder would a mixed slice.
    func feed(_ pcm: Data) {
      state.withLock(\.onPCM)?(pcm)
    }
  }
#endif
