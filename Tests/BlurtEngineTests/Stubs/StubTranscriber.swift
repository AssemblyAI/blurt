import Foundation

@testable import BlurtEngine

actor StubTranscriber: TranscriberProtocol {
  enum Mode {
    case transcript(String)
    case throwError(any Error & Sendable)
    /// Throws at once, without waiting for the feed to end: a request the
    /// service refused (or the network dropped) while the user is still talking.
    case failEarly(any Error & Sendable)
    /// `failEarly`, but parked in the gate first: the request fails mid-recording
    /// at the moment the test opens it.
    case failEarlyAfter(Gate, any Error & Sendable)
  }

  private var mode: Mode

  /// The context handed to each `transcribe` call, in order — what the session
  /// resolved from its press-time capture and actually put on the wire. Only
  /// assertable because that capture is injected (see `testSeams`); against the
  /// real Accessibility read the value depended on whichever app happened to be
  /// frontmost during the test run.
  private(set) var receivedContexts: [TranscriptionContext?] = []
  /// The rewrite handed to each `transcribe` call, in order — the press's
  /// reading of the settings (`PressStyle.rewrite`).
  private(set) var receivedRewrites: [RewriteMode?] = []

  init(mode: Mode) { self.mode = mode }

  /// Answers the next requests with `mode` instead: a key fixed between presses.
  func answer(_ mode: Mode) { self.mode = mode }

  func transcribe(
    frames: AsyncStream<Data>, sampleRate _: Int, context: TranscriptionContext?, rewrite: RewriteMode?
  ) async throws -> DictationTranscript {
    // Context first, then the feed: that is the production order now — the
    // config part leads the body, so the session must have settled the context
    // before it opens the request.
    receivedContexts.append(context)
    receivedRewrites.append(rewrite)
    switch mode {
    case .failEarly(let err):
      throw err

    case let .failEarlyAfter(gate, err):
      await gate.enter()
      throw err

    case .transcript, .throwError:
      break
    }
    try await drainUntilAbandoned(frames)
    switch mode {
    case .transcript(let transcript):
      // No prompt: the stub sends nothing. The rewrite it was handed is what it
      // reports asking for, as a real transcriber does.
      return DictationTranscript(text: transcript, rewrite: rewrite)

    case .throwError(let err), .failEarly(let err), .failEarlyAfter(_, let err):
      throw err
    }
  }

  func warmUp() {
    // No connection to pre-open: the stub never reaches a network.
  }
}
