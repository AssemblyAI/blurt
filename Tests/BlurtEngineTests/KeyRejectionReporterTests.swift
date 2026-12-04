import Foundation
import Synchronization
import Testing

@testable import AssemblyAI
@testable import BlurtAssemblyAI
@testable import BlurtEngine

/// A dictation refused for its key is reported (so a signed-in account renews
/// at once) and still fails, as the engine's `TranscriberError.credentialRejected`
/// so the pipeline routes it to the key. Every other error passes unchanged.
@Suite("Key rejection reporter")
struct KeyRejectionReporterTests {
  /// Answers every dictation with `outcome`.
  private struct Answering: TranscriberProtocol {
    let outcome: Result<String, AssemblyAIError>
    let warmUps: Counter

    func transcribe(
      frames _: AsyncStream<Data>, sampleRate _: Int, context _: TranscriptionContext?, rewrite: RewriteMode?
    ) throws -> DictationTranscript {
      // No prompt: the double sends nothing.
      try DictationTranscript(text: outcome.get(), rewrite: rewrite)
    }

    func warmUp() { _ = warmUps.next() }
  }

  private func run(_ outcome: Result<String, AssemblyAIError>) async -> (reported: Int, error: (any Error)?) {
    let reports = Counter()
    let reporter = KeyRejectionReporter(Answering(outcome: outcome, warmUps: Counter())) { _ = reports.next() }
    do {
      _ = try await reporter.transcribe(
        frames: AsyncStream { $0.finish() }, sampleRate: 16_000, context: nil, rewrite: nil
      )
      return (reports.value, nil)
    } catch {
      return (reports.value, error)
    }
  }

  @Test("a 401 or the API's invalid-key 404 is reported and rethrown as credentialRejected", arguments: [401, 404])
  func rejected(status: Int) async {
    let (reported, error) = await run(.failure(.http(status: status, message: "Invalid API key")))
    #expect(reported == 1)
    #expect(error as? TranscriberError == .credentialRejected)
  }

  @Test("other failures and successes aren't reported, and failures pass through as is")
  func notRejected() async {
    let (serverReported, serverError) = await run(.failure(.http(status: 500, message: "boom")))
    #expect(serverReported == 0)
    guard case .http(let status, let message)? = serverError as? AssemblyAIError else {
      Issue.record("expected AssemblyAIError.http, got \(String(describing: serverError))")
      return
    }
    #expect(status == 500)
    #expect(message == "boom")
    #expect(await run(.failure(.malformedResponse)).reported == 0)
    let (reported, error) = await run(.success("hello"))
    #expect(reported == 0)
    #expect(error == nil)
  }

  @Test("the press's rewrite reaches the wrapped transcriber, and its report comes back as is")
  func passesTheRewriteThrough() async throws {
    let reporter = KeyRejectionReporter(Answering(outcome: .success("hello"), warmUps: Counter())) {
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
    let reporter = KeyRejectionReporter(Answering(outcome: .success(""), warmUps: warmUps)) {
      // A warm-up rejects no key, so there is nothing to report.
    }
    await reporter.warmUp()
    #expect(warmUps.value == 1)
  }
}
