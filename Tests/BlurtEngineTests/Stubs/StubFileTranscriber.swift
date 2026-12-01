import Foundation
import Synchronization

@testable import BlurtEngine

/// The async transcriber with no network: answers every file with `answer`,
/// after reporting `phases`. `gate`, when given, holds each run until a test
/// opens it, so a run can be watched — or deleted — while it is under way.
final class StubFileTranscriber: FileTranscribing {
  let answer: @Sendable (URL) throws -> FileTranscription
  let phases: [FileTranscriptionPhase]
  let gate: AsyncGate?
  /// Every file asked for, in order.
  private let requests = Mutex<[URL]>([])

  /// Every file asked for so far, in order — read out, so a suite needn't
  /// import Synchronization, and `#expect` never holds the `Mutex` itself.
  var requested: [URL] { requests.withLock { $0 } }

  init(
    phases: [FileTranscriptionPhase] = [],
    gate: AsyncGate? = nil,
    answer: @escaping @Sendable (URL) throws -> FileTranscription
  ) {
    self.phases = phases
    self.gate = gate
    self.answer = answer
  }

  /// A transcriber that answers every file with `text` (and `plain`).
  static func answering(_ text: String, plain: String? = nil) -> StubFileTranscriber {
    StubFileTranscriber { _ in FileTranscription(text: text, plainText: plain ?? text) }
  }

  func transcribe(
    fileAt url: URL,
    // The seam's own signature: the provider's conformance passes it on.
    // swiftlint:disable:next unneeded_escaping
    onPhase: @escaping @Sendable (FileTranscriptionPhase) -> Void
  ) async throws -> FileTranscription {
    requests.withLock { $0.append(url) }
    for phase in phases { onPhase(phase) }
    await gate?.wait()
    try Task.checkCancellation()
    return try answer(url)
  }
}
