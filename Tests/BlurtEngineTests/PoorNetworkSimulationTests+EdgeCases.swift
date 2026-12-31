import Foundation
import Synchronization
import Testing

@testable import AssemblyAI
@testable import BlurtAssemblyAI
@testable import BlurtEngine

extension PoorNetworkSimulationTests {
  @Test("abrupt TCP kill mid-preview clears draft, keeps recording, and recovers full audio via HTTP")
  func abruptTCPDropMidPreviewRecoversViaHTTP() async throws {
    let server = try await FakeRealtimeServer.start(behavior: .abruptDropAfterPreview)
    defer { server.stop() }
    let fallback = FakeHTTPTransport { request in
      #expect(request.url?.path.hasSuffix("/v1/transcribe") == true)
      return (200, Data(#"{"text":"Full recovered utterance."}"#.utf8))
    }
    let client = DictationClient(baseURL: { server.url }, transport: fallback)
    let (stream, feed) = AsyncStream.makeStream(of: Data.self)
    let previewCleared = AsyncGate()
    let seenPreviews = Mutex<[String]>([])
    let task = Task {
      try await client.transcribeWithPreview(frames: stream, config: config, apiKey: "key") { text in
        let shouldOpen = seenPreviews.withLock { list -> Bool in
          list.append(text)
          return text.isEmpty && list.contains("Half spoken")
        }
        if shouldOpen { previewCleared.open() }
      }
    }
    let firstHalf = Data(repeating: 0x11, count: 3_200)
    let secondHalf = Data(repeating: 0x22, count: 3_200)
    feed.yield(firstHalf)
    await previewCleared.wait()
    // User keeps speaking after the TCP drop; every later byte must survive.
    feed.yield(secondHalf)
    feed.finish()

    let response = try await task.value
    #expect(response.text == "Full recovered utterance.")
    #expect(fallback.requests.count == 1)
    let body = try #require(fallback.requests.first?.httpBody)
    #expect(body.contains(firstHalf + secondHalf))
    #expect(seenPreviews.withLock { $0 } == ["Half spoken", ""])
  }

  @Test("cancelling during a blackholed handshake exits promptly and never fires buffered fallback")
  func cancelDuringBlackholeHandshakeSendsNoFallback() async throws {
    let blackhole = try await FakeRealtimeServer.start(behavior: .blackhole)
    defer { blackhole.stop() }
    let fallback = FakeHTTPTransport { _ in
      Issue.record("fallback must not run after cancellation")
      return (200, Data(#"{"text":"Should not send"}"#.utf8))
    }
    var client = DictationClient(baseURL: { blackhole.url }, transport: fallback)
    client.previewSendTimeout = .seconds(30)
    let (stream, feed) = AsyncStream.makeStream(of: Data.self)
    defer { feed.finish() }
    feed.yield(Data(repeating: 1, count: 3_200))

    let task = Task {
      try await client.transcribeWithPreview(frames: stream, config: config, apiKey: "key") { _ in
        // No preview updates expected before cancel.
      }
    }
    try await Task.sleep(for: .milliseconds(30))  // wall-clock-ok: lets the blackhole handshake open before cancel
    task.cancel()

    await #expect(throws: CancellationError.self) { try await task.value }
    #expect(fallback.requests.isEmpty)
  }

  @Test("double failure surfaces fallback's network error for timeout, 429, 503, and captive portal HTML")
  func doubleFailureSurfacesFallbackDiagnosis() async throws {
    let failures: [(Result<(Int, Data), URLError>, NetworkFailure)] = [
      (.failure(URLError(.timedOut)), .timedOut),
      (.failure(URLError(.networkConnectionLost)), .connectionLost),
      (.success((429, json(["error": "rate limit"]))), .rateLimited),
      (.success((503, json(["error": "overloaded"]))), .serviceUnavailable),
      (.success((200, Data("<html><body>Sign in to Airport Wi-Fi</body></html>".utf8))), .unexpectedResponse),
    ]
    for (outcome, expected) in failures {
      let server = try await FakeRealtimeServer.start(behavior: .previewFailure(1_011))
      defer { server.stop() }
      let transport = ScriptedTransport { _ in outcome }
      let client = DictationClient(baseURL: { server.url }, transport: transport)
      do {
        _ = try await client.transcribeWithPreview(frames: sampleAudio(), config: config, apiKey: "key") { _ in
          // Preview clears when the socket drops.
        }
        Issue.record("expected double failure to throw for \(expected)")
      } catch {
        #expect(NetworkFailure.classify(error) == expected)
      }
    }
  }

  @Test("DNS, TLS, certificate, and network-load URLError codes all classify as connectionLost")
  func dnsAndTLSErrorsClassifyAsConnectionLost() {
    let codes: [URLError.Code] = [
      .cannotFindHost, .dnsLookupFailed, .cannotConnectToHost, .cannotLoadFromNetwork,
      .secureConnectionFailed, .serverCertificateUntrusted, .serverCertificateHasBadDate,
      .serverCertificateHasUnknownRoot, .serverCertificateNotYetValid,
      .clientCertificateRejected, .clientCertificateRequired,
    ]
    for code in codes {
      let error = URLError(code)
      #expect(NetworkFailure.classify(error) == .connectionLost)
      let state = PipelinePhase.failed(.sttFailed(underlying: error)).overlayState
      #expect(state.pillNotice?.text == "Connection lost")
    }
  }

  @Test("flaky upload drops, unsent submits, and mid-poll outages all recover in AsyncTranscriptionClient")
  func flakyMultiStageFileTranscriptionRecovers() async throws {
    let uploadAttempt = Counter()
    let submitAttempt = Counter()
    let pollAttempt = Counter()
    let transport = ScriptedTransport { request in
      switch request.url?.path {
      case "/v2/upload":
        switch uploadAttempt.next() {
        case 1:
          return .failure(URLError(.networkConnectionLost))

        case 2:
          return .success((503, json(["error": "temporary outage"])))

        default:
          return .success((200, json(["upload_url": "https://cdn.example/flaky"])))
        }

      case "/v2/transcript":
        return submitAttempt.next() == 1
          ? .failure(URLError(.cannotFindHost))
          : .success((200, json(["id": "t-flaky", "status": "queued"])))

      default:
        switch pollAttempt.next() {
        case 1:
          return .failure(URLError(.timedOut))

        case 2:
          return .success((502, Data("<html>Bad Gateway</html>".utf8)))

        default:
          return .success((200, json(["id": "t-flaky", "status": "completed", "text": "All clear."])))
        }
      }
    }
    let file = FileManager.default.temporaryDirectory.appending(path: "flaky-\(UUID().uuidString).m4a")
    try Data([0x0A, 0x0B]).write(to: file)
    defer { try? FileManager.default.removeItem(at: file) }

    let client = AsyncTranscriptionClient(transport: transport, pollInterval: .milliseconds(1))
    let transcript = try await client.transcribe(fileAt: file, apiKey: "k")
    #expect(transcript.text == "All clear.")
    #expect(uploadAttempt.value == 3)
    #expect(submitAttempt.value == 2)
    #expect(pollAttempt.value == 3)
  }

  @Test("abrupt TCP drop mid-meeting delivers prior turns then throws RealtimeError so local audio stays safe")
  func abruptRealtimeDropPreservesPriorTurnsThenThrows() async throws {
    let server = try await FakeRealtimeServer.start(behavior: .abruptDropAfterTurn)
    defer { server.stop() }
    let transcriber = RealtimeTranscriber(apiKey: "key", url: server.url)
    await transcriber.start()
    await transcriber.send(Data(count: 3_200))

    var received: [String] = []
    var caught: (any Error)?
    do {
      for try await turn in transcriber.turns {
        received.append(turn.transcript)
      }
    } catch {
      caught = error
    }
    #expect(received == ["Before drop."])
    #expect(caught is RealtimeError)
  }

  @Test("captive portal and network blips never falsely reject an API key or sign out an OAuth session")
  func captivePortalNeverFalselyInvalidatesCredentials() async {
    let captiveHTML = Data("<html><body>Wi-Fi Captive Portal</body></html>".utf8)
    for (status, body) in [(302, captiveHTML), (451, captiveHTML), (503, captiveHTML), (429, Data())] {
      let transport = FakeHTTPTransport { _ in (status, body) }
      #expect(await APIKeyValidator(transport: transport).validate("valid-key") == .unreachable)
      let oauth = OAuthClient(configuration: testOAuthConfiguration, transport: transport)
      await #expect(throws: OAuthClient.Failure.unreachable) { try await oauth.refresh("refresh-token") }
    }
    let tlsBroken = FakeHTTPTransport.failing(with: URLError(.serverCertificateUntrusted))
    #expect(await APIKeyValidator(transport: tlsBroken).validate("valid-key") == .unreachable)
    let oauth = OAuthClient(configuration: testOAuthConfiguration, transport: tlsBroken)
    await #expect(throws: OAuthClient.Failure.unreachable) { try await oauth.refresh("refresh-token") }
  }

  @Test("offline preview failure through DictationSession stops capture early with No connection notice")
  func sessionEarlyFailureOnOfflineSurfacesNoConnection() async {
    let fixture = makeSession(mode: .failEarly(URLError(.notConnectedToInternet)))
    await fixture.session.press()
    await fixture.session.waitForTerminal()
    let phase = await fixture.session.phase
    #expect(phase.overlayState.pillNotice?.text == "No connection")
    #expect(await fixture.mic.cancelCaptureCalls == 1)
  }
}
