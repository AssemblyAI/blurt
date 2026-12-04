import Foundation
import Synchronization
import Testing

@testable import AssemblyAI
@testable import BlurtAssemblyAI
@testable import BlurtEngine

/// A dictation refused for its key (`TranscriberError.credentialRejected`, as
/// `AssemblyAITranscriber` names it) is reported, so a signed-in account renews
/// at once, and still fails as itself. Every other error passes unreported.
@Suite("Key rejection reporter")
struct KeyRejectionReporterTests {
  /// Throws `failure` at every dictation, or answers "hello" without one.
  private struct Answering: TranscriberProtocol {
    let failure: (any Error & Sendable)?
    let warmUps: Counter

    func transcribe(
      frames _: AsyncStream<Data>, sampleRate _: Int, context _: TranscriptionContext?, rewrite: RewriteMode?
    ) throws -> DictationTranscript {
      if let failure { throw failure }
      // No prompt: the double sends nothing.
      return DictationTranscript(text: "hello", rewrite: rewrite)
    }

    func warmUp() { _ = warmUps.next() }
  }

  private func run(failing failure: (any Error & Sendable)?) async -> (reported: Int, error: (any Error)?) {
    let reports = Counter()
    let reporter = KeyRejectionReporter(Answering(failure: failure, warmUps: Counter())) { _ = reports.next() }
    do {
      _ = try await reporter.transcribe(
        frames: AsyncStream { $0.finish() }, sampleRate: 16_000, context: nil, rewrite: nil
      )
      return (reports.value, nil)
    } catch {
      return (reports.value, error)
    }
  }

  @Test("a refused key is reported and rethrown as is")
  func rejected() async {
    let (reported, error) = await run(failing: TranscriberError.credentialRejected)
    #expect(reported == 1)
    #expect(error as? TranscriberError == .credentialRejected)
  }

  @Test("other failures and successes aren't reported, and failures pass through as is")
  func notRejected() async {
    // A raw 401 is the transcriber's to name: the reporter only reports what it named.
    #expect(await run(failing: AssemblyAIError.http(status: 401, message: "Invalid API key")).reported == 0)
    #expect(await run(failing: TranscriberError.audioTooShort).reported == 0)
    let (serverReported, serverError) = await run(failing: AssemblyAIError.http(status: 500, message: "boom"))
    #expect(serverReported == 0)
    guard case .http(let status, let message)? = serverError as? AssemblyAIError else {
      Issue.record("expected AssemblyAIError.http, got \(String(describing: serverError))")
      return
    }
    #expect(status == 500)
    #expect(message == "boom")
    #expect(await run(failing: AssemblyAIError.malformedResponse).reported == 0)
    let (reported, error) = await run(failing: nil)
    #expect(reported == 0)
    #expect(error == nil)
  }

  @Test("the press's rewrite reaches the wrapped transcriber, and its report comes back as is")
  func passesTheRewriteThrough() async throws {
    let reporter = KeyRejectionReporter(Answering(failure: nil, warmUps: Counter())) {
      // A success rejects no key, so there is nothing to report.
    }
    let report = try await reporter.transcribe(
      frames: AsyncStream { $0.finish() }, sampleRate: 16_000, context: nil, rewrite: .smart
    )
    #expect(report == DictationTranscript(text: "hello", rewrite: .smart))
  }

  @Test("warm-up goes to the wrapped transcriber")
  func warmUp() async {
    let warmUps = Counter()
    let reporter = KeyRejectionReporter(Answering(failure: nil, warmUps: warmUps)) {
      // A warm-up rejects no key, so there is nothing to report.
    }
    await reporter.warmUp()
    #expect(warmUps.value == 1)
  }
}
