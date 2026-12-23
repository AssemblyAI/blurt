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

    func transcribe(
      frames _: AsyncStream<Data>,
      sampleRate _: Int,
      context _: TranscriptionContext?,
      rewrite: RewriteMode?,
      preview: (@Sendable (String) async -> Void)?
    ) async throws -> DictationTranscript {
      if let failure { throw failure }
      await preview?("draft")
      return DictationTranscript(text: "hello", rewrite: rewrite)
    }

    func warmUp() { _ = warmUps.next() }
  }

  /// Each report's fingerprint, in order, and what the dictation threw.
  private func run(
    failing failure: (any Error & Sendable)?
  ) async -> (reported: [CredentialFingerprint?], error: (any Error)?) {
    let reports = Mutex<[CredentialFingerprint?]>([])
    let reporter = KeyRejectionReporter(Answering(failure: failure, warmUps: Counter())) { refused in
      reports.withLock { $0.append(refused) }
    }
    do {
      _ = try await reporter.transcribe(
        frames: AsyncStream { $0.finish() }, sampleRate: 16_000, context: nil, rewrite: nil
      )
      return (reports.withLock { $0 }, nil)
    } catch {
      return (reports.withLock { $0 }, error)
    }
  }

  @Test("a refused key is reported, naming the key, and rethrown as is")
  func rejected() async {
    let refused = CredentialFingerprint("refused-key")
    let (reported, error) = await run(failing: TranscriberError.credentialRejected(refused))
    #expect(reported == [refused])
    #expect(error as? TranscriberError == .credentialRejected(refused))
  }

  @Test("other failures and successes aren't reported, and failures pass through as is")
  func notRejected() async {
    // A raw 401 is the transcriber's to name: the reporter only reports what it named.
    #expect(await run(failing: AssemblyAIError.http(status: 401, message: "Invalid API key")).reported.isEmpty)
    #expect(await run(failing: TranscriberError.audioTooShort).reported.isEmpty)
    let (serverReported, serverError) = await run(failing: AssemblyAIError.http(status: 500, message: "boom"))
    #expect(serverReported.isEmpty)
    guard case .http(let status, let message)? = serverError as? AssemblyAIError else {
      Issue.record("expected AssemblyAIError.http, got \(String(describing: serverError))")
      return
    }
    #expect(status == 500)
    #expect(message == "boom")
    #expect(await run(failing: AssemblyAIError.malformedResponse).reported.isEmpty)
    let (reported, error) = await run(failing: nil)
    #expect(reported.isEmpty)
    #expect(error == nil)
  }

  @Test("the press's rewrite reaches the wrapped transcriber, and its report comes back as is")
  func passesTheRewriteThrough() async throws {
    let reporter = KeyRejectionReporter(Answering(failure: nil, warmUps: Counter())) { _ in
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
    let reporter = KeyRejectionReporter(Answering(failure: nil, warmUps: warmUps)) { _ in
      // A warm-up rejects no key, so there is nothing to report.
    }
    await reporter.warmUp()
    #expect(warmUps.value == 1)
  }

  @Test("preview callbacks pass through to the wrapped transcriber and still report key rejections")
  func passesPreviewThrough() async throws {
    let drafts = Mutex([String]())
    let reporter = KeyRejectionReporter(Answering(failure: nil, warmUps: Counter())) { _ in
      // A success rejects no key, so there is nothing to report.
    }
    let report = try await reporter.transcribe(
      frames: AsyncStream { $0.finish() }, sampleRate: 16_000, context: nil, rewrite: .fast
    ) { text in
      drafts.withLock { $0.append(text) }
    }
    #expect(report == DictationTranscript(text: "hello", rewrite: .fast))
    #expect(drafts.withLock { $0 } == ["draft"])

    let refused = CredentialFingerprint("refused-preview-key")
    let reports = Mutex<[CredentialFingerprint?]>([])
    let failing = KeyRejectionReporter(
      Answering(failure: TranscriberError.credentialRejected(refused), warmUps: Counter())
    ) { refused in reports.withLock { $0.append(refused) } }
    await #expect(throws: TranscriberError.credentialRejected(refused)) {
      _ = try await failing.transcribe(
        frames: AsyncStream { $0.finish() }, sampleRate: 16_000, context: nil, rewrite: nil
      ) { _ in
        // The wrapped transcriber throws before emitting any preview.
      }
    }
    #expect(reports.withLock { $0 } == [refused])
  }
}
