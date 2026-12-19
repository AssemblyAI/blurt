import Foundation
import Testing

@testable import BlurtAssemblyAI
@testable import BlurtEngine

struct DictationUploadMinimumTests {
  @Test(
    "The upload producer refuses a short recording and closes one exactly at the minimum",
    arguments: [3_198, 3_200])
  func minimumRecording(bytes: Int) async throws {
    let transport = FakeHTTPTransport { _ in (200, json(["text": "Hello."])) }
    let transcriber = AssemblyAITranscriber(apiKeyProvider: { "test-key" }, transport: transport)
    let frames = AsyncStream<Data> { continuation in
      continuation.yield(Data(count: bytes))
      continuation.finish()
    }
    do {
      let reply = try await transcriber.transcribe(
        frames: frames, sampleRate: RecordingLimits.sampleRate, context: nil, rewrite: nil
      )
      #expect(bytes == 3_200)
      #expect(reply.text == "Hello.")
      #expect(transport.requests.count == 1)
    } catch TranscriberError.audioTooShort {
      #expect(bytes == 3_198)
      #expect(transport.requests.isEmpty)
    }
  }

  @Test("A transcriber that reports too little audio after release leaves the session idle")
  func shortUpload() async {
    let fixture = makeSession(mode: .throwError(TranscriberError.audioTooShort))
    await fixture.session.dictate()
    let phase = await fixture.session.phase
    let pasted = await fixture.injector.inserted
    #expect(phase == .idle)
    #expect(pasted.isEmpty)
    #expect(fixture.log.failures.isEmpty)
  }
}
