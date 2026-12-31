import Foundation
import Synchronization
import Testing

@testable import AssemblyAI
@testable import BlurtAssemblyAI
@testable import BlurtEngine

/// Simulates terrible network conditions end-to-end across the SDK and engine:
/// offline at press time, blackholed WebSocket handshakes, captive-portal HTML
/// responses, rate limits, server outages, slow-network pill escalation,
/// upload-retry progress resets, and stalled realtime meeting sockets.
@Suite("Poor network simulation", .serialized, .timeLimit(.minutes(1)))
struct PoorNetworkSimulationTests {
  private struct DiagnosisCase: Sendable {
    let error: any Error
    let kind: NetworkFailure
    let pill: String
    let keyboard: String
  }

  /// A `URLProtocol` stub that immediately fails every request with a scripted
  /// `URLError` (used to exercise `URLSessionWebSocketTask` offline failures).
  private final class OfflineURLProtocol: URLProtocol, @unchecked Sendable {
    private static let errorBox = Mutex<URLError>(URLError(.notConnectedToInternet))

    static func setFailure(_ error: URLError) {
      errorBox.withLock { $0 = error }
    }

    override static func canInit(with _: URLRequest) -> Bool { true }
    override static func canonicalRequest(for request: URLRequest) -> URLRequest { request }

    override func startLoading() {
      let error = Self.errorBox.withLock { $0 }
      client?.urlProtocol(self, didFailWithError: error)
    }

    override func stopLoading() {
      // Nothing to stop for an immediate failure.
    }
  }

  private static let diagnosisCases: [DiagnosisCase] = [
    .init(
      error: URLError(.notConnectedToInternet),
      kind: .offline,
      pill: "No connection",
      keyboard: "No internet connection. Try again."
    ),
    .init(
      error: URLError(.dataNotAllowed),
      kind: .offline,
      pill: "No connection",
      keyboard: "No internet connection. Try again."
    ),
    .init(
      error: URLError(.timedOut),
      kind: .timedOut,
      pill: "Connection timed out",
      keyboard: "Connection timed out. Try again."
    ),
    .init(
      error: URLError(.networkConnectionLost),
      kind: .connectionLost,
      pill: "Connection lost",
      keyboard: "Connection lost. Try again."
    ),
    .init(
      error: URLError(.cannotFindHost),
      kind: .connectionLost,
      pill: "Connection lost",
      keyboard: "Connection lost. Try again."
    ),
    .init(
      error: POSIXError(.ECONNRESET),
      kind: .connectionLost,
      pill: "Connection lost",
      keyboard: "Connection lost. Try again."
    ),
    .init(
      error: AssemblyAIError.malformedResponse,
      kind: .unexpectedResponse,
      pill: "Unexpected response",
      keyboard: "Unexpected response. Check your connection."
    ),
    .init(
      error: GatewayChatError.malformed,
      kind: .unexpectedResponse,
      pill: "Unexpected response",
      keyboard: "Unexpected response. Check your connection."
    ),
    .init(
      error: AssemblyAIError.http(status: 429, message: nil),
      kind: .rateLimited,
      pill: "Service busy",
      keyboard: "Too many requests. Try again shortly."
    ),
    .init(
      error: GatewayChatError.status(503),
      kind: .serviceUnavailable,
      pill: "Service unavailable",
      keyboard: "Service temporarily unavailable. Try again."
    ),
    .init(
      error: SpeechSynthesisError.timedOut,
      kind: .timedOut,
      pill: "Connection timed out",
      keyboard: "Connection timed out. Try again."
    ),
  ]

  let config = DictationConfig(
    sampleRate: 16_000, channels: 1, sttPrompt: "", keytermsPrompt: [], llmInstruction: "Clean up."
  )

  func sampleAudio() -> AsyncStream<Data> {
    AsyncStream { feed in
      feed.yield(Data(repeating: 1, count: 3_200))
      feed.finish()
    }
  }

  @Test("blackholed WebSocket handshake hits previewSendTimeout and recovers via buffered HTTP")
  func blackholePreviewHandshakeFallsBackToHTTP() async throws {
    let blackhole = try await FakeRealtimeServer.start(behavior: .blackhole)
    defer { blackhole.stop() }
    let fallback = FakeHTTPTransport { request in
      #expect(request.url?.path.hasSuffix("/v1/transcribe") == true)
      return (200, Data(#"{"text":"Recovered from blackhole."}"#.utf8))
    }
    var client = DictationClient(baseURL: { blackhole.url }, transport: fallback)
    client.previewSendTimeout = .milliseconds(150)

    let response = try await client.transcribeWithPreview(
      frames: sampleAudio(),
      config: config,
      apiKey: "key"
    ) { _ in
      // No preview updates arrive from a blackhole socket.
    }
    #expect(response.text == "Recovered from blackhole.")
    #expect(fallback.requests.count == 1)
  }

  @Test("offline at dictation preview start fails fast without waiting for release")
  func offlinePreviewFailsFast() async throws {
    for code in [URLError.Code.notConnectedToInternet, .dataNotAllowed, .internationalRoamingOff] {
      OfflineURLProtocol.setFailure(URLError(code))
      let configuration = URLSessionConfiguration.ephemeral
      configuration.protocolClasses = [OfflineURLProtocol.self]
      let session = URLSession(configuration: configuration)
      let client = DictationClient(
        baseURL: { URL(literal: "https://example.invalid") },
        transport: session
      )
      let (stream, feed) = AsyncStream.makeStream(of: Data.self)
      defer { feed.finish() }
      // Keep the audio stream open (simulating a user still speaking): offline
      // must fail immediately rather than sitting in `await recording`.
      feed.yield(Data(repeating: 1, count: 3_200))

      let thrown = try await #require(throws: URLError.self) {
        try await client.transcribeWithPreview(frames: stream, config: config, apiKey: "key") { _ in
          // No preview updates arrive while offline.
        }
      }
      #expect(thrown.code == code)
    }
  }

  @Test("network failures map to specific Mac pill notices, iOS keyboard copy, and Library recovery")
  func networkFailureClassification() {
    for item in Self.diagnosisCases {
      let classified = NetworkFailure.classify(item.error)
      #expect(classified == item.kind)
      #expect(classified?.pillNotice.text == item.pill)
      #expect(classified?.keyboardMessage == item.keyboard)
      #expect(classified?.recoveryMessage.isEmpty == false)
    }

    let decodingError = DecodingError.dataCorrupted(.init(codingPath: [], debugDescription: "HTML captive portal"))
    #expect(NetworkFailure.classify(decodingError) == .unexpectedResponse)
    #expect(NetworkFailure.classify(AssemblyAIError.http(status: 400, message: "bad")) == nil)
    #expect(NetworkFailure.classify(GatewayChatError.empty) == nil)
    #expect(NetworkFailure.classify(SpeechSynthesisError.server("HTTP 400")) == nil)
  }

  @Test("Mac overlay pill exposes slow-connection copy only for network-bound working states")
  func overlaySlowPillText() {
    #expect(OverlayUIState.processing.slowPillText == "Slow connection…")
    #expect(OverlayUIState.rewriting.slowPillText == "Still rewriting…")
    #expect(OverlayUIState.composing.slowPillText == "Still writing…")
    #expect(OverlayUIState.commanding.slowPillText == "Still working…")
    for nonNetwork in [OverlayUIState.idle, .connecting, .recording, .speaking, .pasted, .noTarget, .done, .noted] {
      #expect(nonNetwork.slowPillText == nil)
    }
    #expect(OverlayUIState.error(message: "fail").slowPillText == nil)
  }

  @MainActor
  @Test("Rewrite, Compose, Command, and Library recovery surface specific network diagnoses")
  func commandAndLibraryNetworkDiagnoses() {
    #if os(macOS)
      let timeoutPill = VoiceCommandRun.failure(URLError(.timedOut))
      #expect(timeoutPill.pillNotice?.text == "Connection timed out")

      let rateLimitPill = VoiceCommandRun.failure(GatewayChatError.status(429))
      #expect(rateLimitPill.pillNotice?.text == "Service busy")

      let captivePortal = DecodingError.dataCorrupted(.init(codingPath: [], debugDescription: "HTML"))
      #expect(
        TranscriptsModel.recovery(from: captivePortal)
          == "Received an unexpected response. Check your Wi-Fi or proxy and try again."
      )
      #expect(
        TranscriptsModel.recovery(from: URLError(.notConnectedToInternet))
          == "Check your internet connection and try again."
      )
    #endif
  }

  @Test("APIKeyValidator and OAuthClient enforce bounded request timeouts")
  func boundedSetupAndAuthTimeouts() async throws {
    let validatorTransport = FakeHTTPTransport { _ in (200, Data()) }
    _ = await APIKeyValidator(transport: validatorTransport).validate("test-key")
    #expect(validatorTransport.requests.first?.timeoutInterval == APIKeyValidator.timeout)

    let oauthTransport = FakeHTTPTransport { _ in (200, json(["access_token": "tok"])) }
    let oauthClient = OAuthClient(configuration: testOAuthConfiguration, transport: oauthTransport)
    _ = try await oauthClient.refresh("rt")
    #expect(oauthTransport.requests.first?.timeoutInterval == OAuthClient.timeout)
  }

  @Test("AsyncTranscriptionClient resets upload progress on retry and sets explicit timeouts")
  func asyncUploadRetryResetsProgressAndSetsTimeouts() async throws {
    let attempts = Counter()
    let timeouts = Mutex<[TimeInterval]>([])
    let transport = ScriptedTransport { request in
      timeouts.withLock { $0.append(request.timeoutInterval) }
      switch request.url?.path {
      case "/v2/upload":
        if attempts.next() == 1 {
          return .failure(URLError(.networkConnectionLost))
        }
        return .success((200, json(["upload_url": "https://cdn.example/audio"])))

      case "/v2/transcript":
        return .success((200, json(["id": "t-slow", "status": "queued"])))

      default:
        return .success((200, json(["id": "t-slow", "status": "completed", "text": "Survived outage."])))
      }
    }
    let file = FileManager.default.temporaryDirectory.appending(path: "poor-net-\(UUID().uuidString).m4a")
    try Data([0x01, 0x02]).write(to: file)
    defer { try? FileManager.default.removeItem(at: file) }

    let phases = Mutex<[AsyncTranscriptionClient.Phase]>([])
    let client = AsyncTranscriptionClient(transport: transport, pollInterval: .milliseconds(1))
    let transcript = try await client.transcribe(fileAt: file, apiKey: "k") { phase in
      phases.withLock { $0.append(phase) }
    }
    #expect(transcript.text == "Survived outage.")
    #expect(attempts.value == 2)
    let seenPhases = phases.withLock { $0 }
    #expect(seenPhases.filter { $0 == .uploading(fractionSent: 0) }.count == 2)
    let seenTimeouts = timeouts.withLock { $0 }
    #expect(seenTimeouts.contains(AsyncTranscriptionClient.uploadTimeout))
    #expect(seenTimeouts.contains(AsyncTranscriptionClient.pollTimeout))
  }
}

extension PoorNetworkSimulationTests {
  @Test("RealtimeTranscriber closes a stalled live connection once its backlog exceeds pendingByteCap")
  func realtimeBacklogCapClosesStalledSession() async throws {
    let blackhole = try await FakeRealtimeServer.start(behavior: .blackhole)
    defer { blackhole.stop() }
    let transcriber = RealtimeTranscriber(
      apiKey: "key",
      url: blackhole.url,
      speechModel: nil,
      userAgent: nil,
      limits: .init(pendingByteCap: 6_400)
    )
    await transcriber.start()
    let turns = transcriber.turns

    await transcriber.send(Data(count: 3_200))
    await transcriber.send(Data(count: 3_200))
    await transcriber.send(Data(count: 4_000))

    var caught: (any Error)?
    do {
      for try await _ in turns {
        // Expect the stalled-backlog error to terminate the stream.
      }
    } catch {
      caught = error
    }
    #expect(caught as? RealtimeError == .connection("Live connection stalled."))
  }
}
