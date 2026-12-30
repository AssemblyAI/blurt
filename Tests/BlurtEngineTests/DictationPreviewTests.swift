import Foundation
import Network
import Synchronization
import Testing

@testable import AssemblyAI

@Suite("Dictation with live preview")
struct DictationPreviewTests {
  private struct PreviewRun {
    let result: DictationResponse
    let updates: [String]
    let server: FakeRealtimeServer
    let transport: FakeHTTPTransport
  }

  private let config = DictationConfig(
    sampleRate: 16_000, channels: 1, sttPrompt: "Prior", keytermsPrompt: ["Blurt"], llmInstruction: "Clean up."
  )

  private func frames() -> AsyncStream<Data> {
    AsyncStream { feed in
      feed.yield(Data(repeating: 1, count: 999))
      feed.yield(Data(repeating: 1, count: 2_401))
      feed.finish()
    }
  }

  private func runPreview(behavior: FakeRealtimeServer.Behavior, apiKey: String = "key") async throws -> PreviewRun {
    let server = try await FakeRealtimeServer.start(behavior: behavior)
    defer { server.stop() }
    let transport = FakeHTTPTransport.failing(with: URLError(.badServerResponse))
    let client = DictationClient(baseURL: { server.url }, transport: transport)
    let updates = Mutex([String]())
    let result = try await client.transcribeWithPreview(frames: frames(), config: config, apiKey: apiKey) { value in
      updates.withLock { $0.append(value) }
    }
    return PreviewRun(result: result, updates: updates.withLock { $0 }, server: server, transport: transport)
  }

  @Test("The configured data zone and authorization travel on the secure socket")
  func endpoint() throws {
    let client = DictationClient { URL(literal: "https://example.com") }
    let request = try client.previewRequest(apiKey: "test-key")
    #expect(request.url?.absoluteString == "wss://example.com/v1/transcribe/preview")
    #expect(request.value(forHTTPHeaderField: "Authorization") == "test-key")
    #expect(request.timeoutInterval == DictationClient.requestTimeoutSeconds)

    let loopback = DictationClient { URL(literal: "http://127.0.0.1:8080") }
    let localRequest = try loopback.previewRequest(apiKey: "test-key")
    #expect(localRequest.url?.absoluteString == "ws://127.0.0.1:8080/v1/transcribe/preview")
  }

  @Test("Revisions replace the previous turn, and preview loss still yields the cleaned result")
  func revisions() async throws {
    let run = try await runPreview(behavior: .preview, apiKey: "test-key")
    #expect(run.updates == ["meat", "Meet me", "Meet me on Friday.", ""])
    #expect(run.result.text == "raw")
    #expect(run.result.llmResponse == "Clean.")
    #expect(run.server.authorization == "test-key")
    let data = try #require(run.server.config)
    let body = try #require(JSONSerialization.jsonObject(with: data) as? [String: Any])
    #expect((body["preview"] as? [String: String])?.isEmpty == true)
    #expect(body["keyterms_prompt"] as? [String] == ["Blurt"])
    #expect(body["llm_instruction"] as? String == "Clean up.")
    #expect(run.server.chunkSizes == [1_600, 1_600, 1_600])
    #expect(run.server.terminated)
    #expect(run.transport.requests.isEmpty)
  }

  @Test(
    "A lost session sends the unpadded recording exactly once without preview", arguments: [1_006, 1_011, 1_012, 1_013])
  func interrupted(code: Int) async throws {
    let server = try await FakeRealtimeServer.start(behavior: .previewFailure(code))
    defer { server.stop() }
    let transport = FakeHTTPTransport { _ in (200, Data(#"{"text":"Recovered."}"#.utf8)) }
    let client = DictationClient(baseURL: { server.url }, transport: transport)
    let response = try await client.transcribeWithPreview(frames: frames(), config: config, apiKey: "key") { value in
      #expect(value.isEmpty)
    }
    #expect(response.text == "Recovered.")
    #expect(transport.requests.count == 1)
    let request = try #require(transport.requests.first)
    #expect(request.url?.path.hasSuffix("/v1/transcribe") == true)
    let body = try #require(request.httpBody)
    #expect(body.contains(Data(repeating: 1, count: 3_400)))
    #expect(!body.contains(Data(repeating: 1, count: 3_401)))
    #expect(!body.contains(Data("preview".utf8)))
  }

  @Test("Loss mid-speech keeps the rest of the recording, unless cancelled", arguments: [true, false])
  func lostWhileSpeaking(cancel: Bool) async throws {
    let server = try await FakeRealtimeServer.start(behavior: .previewFailure(1_011))
    defer { server.stop() }
    let transport = FakeHTTPTransport { _ in (200, Data(#"{"text":"Entire recording."}"#.utf8)) }
    let client = DictationClient(baseURL: { server.url }, transport: transport)
    let (stream, feed) = AsyncStream.makeStream(of: Data.self)
    let lost = AsyncGate()
    let task = Task {
      defer { lost.open() }
      return try await client.transcribeWithPreview(frames: stream, config: config, apiKey: "key") { _ in
        lost.open()
      }
    }
    feed.yield(Data(repeating: 2, count: 3_200))
    await lost.wait()
    #expect(transport.requests.isEmpty)
    if cancel { task.cancel() }
    feed.yield(Data(repeating: 3, count: 3_200))
    feed.finish()
    if cancel {
      await #expect(throws: CancellationError.self) { try await task.value }
      #expect(transport.requests.isEmpty)
    } else {
      let result = try await task.value
      #expect(result.text == "Entire recording.")
      let audio = Data(repeating: 2, count: 3_200) + Data(repeating: 3, count: 3_200)
      #expect(transport.requests.first?.httpBody?.contains(audio) == true)
    }
  }

  @Test("A refused session never resends audio", arguments: [1_008, 3_006, 3_007, 3_008])
  func refused(code: Int) async throws {
    let server = try await FakeRealtimeServer.start(behavior: .previewFailure(code))
    defer { server.stop() }
    let transport = FakeHTTPTransport.failing(with: URLError(.badServerResponse))
    let client = DictationClient(baseURL: { server.url }, transport: transport)
    await #expect(throws: AssemblyAIError.self) {
      try await client.transcribeWithPreview(frames: frames(), config: config, apiKey: "key") { value in
        #expect(value.isEmpty)
      }
    }
    #expect(transport.requests.isEmpty)
  }

  @Test(
    "A transport close without session.result recovers via buffered HTTP",
    arguments: [
      NWProtocolWebSocket.CloseCode.protocolCode(.normalClosure),
      NWProtocolWebSocket.CloseCode.protocolCode(.goingAway),
    ]
  )
  func transportCloseRecovers(code: NWProtocolWebSocket.CloseCode) async throws {
    let server = try await FakeRealtimeServer.start(behavior: .previewClosesTransport(code))
    defer { server.stop() }
    let transport = FakeHTTPTransport { _ in (200, Data(#"{"text":"Recovered after lock."}"#.utf8)) }
    let client = DictationClient(baseURL: { server.url }, transport: transport)
    let response = try await client.transcribeWithPreview(frames: frames(), config: config, apiKey: "key") { _ in
      // Preview updates are ignored for transport-close fallback checks.
    }
    #expect(response.text == "Recovered after lock.")
    #expect(transport.requests.count == 1)
  }

  @Test("A preview session stalled after session.terminate times out and falls back to /v1/transcribe")
  func stalledTerminateFallsBack() async throws {
    let server = try await FakeRealtimeServer.start(behavior: .previewStallsOnTerminate)
    defer { server.stop() }
    let transport = FakeHTTPTransport { _ in (200, Data(#"{"text":"Timed out fallback."}"#.utf8)) }
    var client = DictationClient(baseURL: { server.url }, transport: transport)
    client.previewTerminationTimeout = .milliseconds(50)
    let response = try await client.transcribeWithPreview(frames: frames(), config: config, apiKey: "key") { _ in
      // Preview updates are ignored for this timeout fallback test.
    }
    #expect(response.text == "Timed out fallback.")
    #expect(transport.requests.count == 1)
  }

  @Test("Unknown events and non-fatal errors with unexpected field types are skipped cleanly")
  func lenientPreviewEvents() async throws {
    let run = try await runPreview(behavior: .previewLenientEvents)
    #expect(run.updates == ["Still works"])
    #expect(run.result.text == "raw")
    #expect(run.result.llmResponse == "Clean.")
  }

  @Test("Malformed session.result and HTML fallback bodies surface AssemblyAIError.malformedResponse")
  func malformedBodiesMapToAssemblyAIError() async throws {
    let malformedServer = try await FakeRealtimeServer.start(behavior: .previewMalformedResult)
    defer { malformedServer.stop() }
    let malformedClient = DictationClient(
      baseURL: { malformedServer.url },
      transport: FakeHTTPTransport.failing(with: URLError(.badServerResponse))
    )
    await #expect {
      _ = try await malformedClient.transcribeWithPreview(frames: frames(), config: config, apiKey: "key") { _ in
        // No preview updates expected on malformed result.
      }
    } throws: { error in
      if case AssemblyAIError.malformedResponse = error { true } else { false }
    }

    let fallbackServer = try await FakeRealtimeServer.start(behavior: .previewFailure(1_011))
    defer { fallbackServer.stop() }
    let htmlFallback = FakeHTTPTransport { _ in (200, Data("<html>Captive portal</html>".utf8)) }
    let fallbackClient = DictationClient(baseURL: { fallbackServer.url }, transport: htmlFallback)
    await #expect {
      _ = try await fallbackClient.transcribeWithPreview(frames: frames(), config: config, apiKey: "key") { _ in
        // Fallback response is non-JSON HTML.
      }
    } throws: { error in
      if case AssemblyAIError.malformedResponse = error { true } else { false }
    }
  }
}
