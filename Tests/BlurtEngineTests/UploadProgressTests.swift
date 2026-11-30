import Foundation
import Synchronization
import Testing

@testable import AssemblyAI

/// The async upload's progress: the bytes the transport reports sent reach the
/// caller as `.uploading(fractionSent:)`, before transcription starts — what
/// fills the Library's progress bar.
@Suite("Upload progress")
struct UploadProgressTests {
  private static func json(_ object: [String: Any]) -> Data {
    (try? JSONSerialization.data(withJSONObject: object)) ?? Data()
  }

  @Test("the upload's bytes sent are reported as it goes, then transcription")
  func reportsBytesSent() async throws {
    let transport = FakeHTTPTransport(reportingBodyProgress: true) { request in
      switch request.url?.path ?? "" {
      case "/v2/upload":
        (200, Self.json(["upload_url": "https://cdn.example/abc"]))

      default:
        (200, Self.json(["id": "t1", "status": "completed", "text": "Hi."]))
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

  @Test("an upload of unknown length reports nothing")
  func unknownLengthIsSilent() {
    let reported = Mutex<[Double]>([])
    let delegate = UploadProgressDelegate { fraction in reported.withLock { $0.append(fraction) } }
    let task = URLSession.shared.dataTask(with: URL(literal: "https://example.com"))
    delegate.urlSession(
      URLSession.shared,
      task: task,
      didSendBodyData: 10,
      totalBytesSent: 10,
      totalBytesExpectedToSend: NSURLSessionTransferSizeUnknown
    )
    #expect(reported.withLock { $0 }.isEmpty)
  }
}
