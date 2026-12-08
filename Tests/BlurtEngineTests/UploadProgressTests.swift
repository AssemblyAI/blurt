import Foundation
import Synchronization
import Testing

@testable import AssemblyAI

/// The async upload's progress: the bytes the transport reports sent reach the
/// caller as `.uploading(fractionSent:)`, before transcription starts — what
/// fills the Library's progress bar.
@Suite("Upload progress")
struct UploadProgressTests {
  @Test("the upload's bytes sent are reported as it goes, then transcription")
  func reportsBytesSent() async throws {
    let transport = FakeHTTPTransport(reportingBodyProgress: true) { request in
      switch request.url?.path ?? "" {
      case "/v2/upload":
        (200, json(["upload_url": "https://cdn.example/abc"]))

      default:
        (200, json(["id": "t1", "status": "completed", "text": "Hi."]))
      }
    }
    let client = AsyncTranscriptionClient(transport: transport, pollInterval: .zero)
    let phases = Mutex<[AsyncTranscriptionClient.Phase]>([])
    _ = try await withScratchAudioFile { url in
      try await client.transcribe(fileAt: url, apiKey: "key") { phase in
        phases.withLock { $0.append(phase) }
      }
    }
    // "audio bytes": 11 bytes, half of them 5.
    let expected: [AsyncTranscriptionClient.Phase] = [
      .uploading(fractionSent: 0),
      .uploading(fractionSent: 5.0 / 11.0),
      .uploading(fractionSent: 1),
      .transcribing,
    ]
    #expect(phases.withLock { $0 } == expected)
  }

  @Test("steps too small to see are dropped; the end, and a retry's restart, are not")
  func smallStepsAreDropped() {
    let reported = Mutex<[Double]>([])
    let delegate = UploadProgressDelegate { fraction in reported.withLock { $0.append(fraction) } }
    let task = URLSession.shared.dataTask(with: URL(literal: "https://example.com"))
    // Of 10,000 bytes: 0.5%, then 0.6% (under a step on), 2%, 99.9% (a retry
    // follows from 0), 0%, 0.5% (exactly one step on, so it counts), then all
    // of it — twice, as URLSession can, which reports the end once.
    for sent in [50, 60, 200, 9_990, 0, 50, 10_000, 10_000] as [Int64] {
      delegate.urlSession(
        URLSession.shared,
        task: task,
        didSendBodyData: 0,
        totalBytesSent: sent,
        totalBytesExpectedToSend: 10_000
      )
    }
    #expect(reported.withLock { $0 } == [0.005, 0.02, 0.999, 0, 0.005, 1])
  }

  /// -1 is `NSURLSessionTransferSizeUnknown`; 0 is an empty body, whose 0 of 0
  /// has no share either — divided, it would be NaN, and `min` would report it as the end.
  @Test(
    "an upload of unknown or zero length reports nothing",
    arguments: [NSURLSessionTransferSizeUnknown, 0] as [Int64]
  )
  func unknownLengthIsSilent(expected: Int64) {
    let reported = Mutex<[Double]>([])
    let delegate = UploadProgressDelegate { fraction in reported.withLock { $0.append(fraction) } }
    let task = URLSession.shared.dataTask(with: URL(literal: "https://example.com"))
    delegate.urlSession(
      URLSession.shared,
      task: task,
      didSendBodyData: 0,
      totalBytesSent: 0,
      totalBytesExpectedToSend: expected
    )
    #expect(reported.withLock { $0 }.isEmpty)
  }
}
