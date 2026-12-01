import Foundation
import Synchronization
import Testing

@testable import BlurtEngine

/// Stands in for `DictationLog` behind the session's log seams, recording what
/// would have been written. Reachable from the `@Sendable` seam closures, hence a
/// `Mutex`-guarded class rather than an actor.
final class RecordedLog: Sendable {
  struct Transcript: Sendable, Equatable {
    let text: String
    let context: TranscriptionContext?
    /// The phase the dictation ended in, which the log names.
    let outcome: PipelinePhase
    /// The contextual prompt the transcriber reported sending.
    var prompt = ""
    /// The rewrite the transcriber reported asking for.
    var rewrite: RewriteMode?
  }

  struct Failure: Sendable {
    let error: BlurtError
    let context: TranscriptionContext?
  }

  private struct State {
    var transcripts: [Transcript] = []
    var failures: [Failure] = []
  }

  private let state = Mutex(State())

  var transcripts: [Transcript] { state.withLock { $0.transcripts } }
  var failures: [Failure] { state.withLock { $0.failures } }
  /// The stable case labels of the recorded failures — what `errors.jsonl` would
  /// aggregate on, and the readable form for an assertion.
  var failureNames: [String] { failures.map(\.error.diagnosticName) }

  /// `sent` is the transcriber's report of its request, of which the log keeps
  /// the prompt and the rewrite.
  func recordTranscript(
    _ text: String, context: TranscriptionContext?, outcome: PipelinePhase, sent: DictationTranscript
  ) {
    let entry = Transcript(
      text: text, context: context, outcome: outcome, prompt: sent.contextPrompt, rewrite: sent.rewrite
    )
    state.withLock { $0.transcripts.append(entry) }
  }

  func recordFailure(_ error: BlurtError, context: TranscriptionContext?) {
    state.withLock { $0.failures.append(Failure(error: error, context: context)) }
  }
}
