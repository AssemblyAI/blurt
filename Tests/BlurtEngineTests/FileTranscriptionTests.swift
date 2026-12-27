import CoreAudio
import Foundation
import Synchronization
import Testing

@testable import AssemblyAI
@testable import BlurtAssemblyAI
@testable import BlurtEngine

/// File transcription: the async API's upload → submit → poll flow, how
/// speaker turns are written out, the gateway transforms, and the saved history.
@Suite("File transcription")
struct FileTranscriptionTests {
  // MARK: - Async API

  @Test("uploads the raw file, submits it with speaker labels, polls until completed")
  func asyncFlow() async throws {
    let polls = Mutex(0)
    let submitted = Mutex(Data())
    let transport = FakeHTTPTransport { request in
      let path = request.url?.path ?? ""
      #expect(request.value(forHTTPHeaderField: "Authorization") == "key")
      switch (request.httpMethod, path) {
      case ("POST", "/v2/upload"):
        #expect(request.httpBody == Data("audio bytes".utf8))
        return (200, json(["upload_url": "https://cdn.example/abc"]))

      case ("POST", "/v2/transcript"):
        submitted.withLock { $0 = request.httpBody ?? Data() }
        return (200, json(["id": "t1", "status": "queued"]))

      case ("GET", "/v2/transcript/t1"):
        let count = polls.withLock { polled in
          polled += 1
          return polled
        }
        return count < 2
          ? (200, json(["id": "t1", "status": "processing"]))
          : (200, json(["id": "t1", "status": "completed", "text": "Hello there."]))

      default:
        Issue.record("unexpected request \(request.httpMethod ?? "") \(path)")
        return (500, Data())
      }
    }
    let client = AsyncTranscriptionClient(transport: transport, pollInterval: .zero)
    let phases = Mutex<[AsyncTranscriptionClient.Phase]>([])
    let transcript = try await withScratchAudioFile { url in
      try await client.transcribe(fileAt: url, apiKey: "key") { phase in
        phases.withLock { $0.append(phase) }
      }
    }
    #expect(transcript.text == "Hello there.")
    // The fake transport sends no bytes to hear, so the upload stays at 0.
    #expect(phases.withLock { $0 } == [.uploading(fractionSent: 0), .transcribing])
    #expect(polls.withLock { $0 } == 2)
    let body = try jsonObject(submitted.withLock { $0 })
    #expect(body["audio_url"] as? String == "https://cdn.example/abc")
    #expect(body["speaker_labels"] as? Bool == true)
    // Only documented fields, and nothing that pins a model or a language.
    #expect(Set(body.keys) == ["audio_url", "speaker_labels"])
  }

  @Test("FileTranscriber selects assemblyai-stt-3-7 with universal-2 fallback while the SDK stays defaultless")
  func fileTranscriberSpeechModels() async throws {
    let bodies = Mutex<[Data]>([])
    let transport = FakeHTTPTransport { request in
      if request.url?.path == "/v2/upload" {
        return (200, json(["upload_url": "https://cdn.example/abc"]))
      }
      bodies.withLock { $0.append(request.httpBody ?? Data()) }
      return (200, json(["id": "t1", "status": "completed", "text": "Hi."]))
    }
    let client = FileTranscriber.client(transport: transport, pollInterval: .zero)
    let explicit = AsyncTranscriptionClient(
      transport: transport,
      pollInterval: .zero,
      speechModels: ["universal-2"]
    )
    try await withScratchAudioFile { url in
      _ = try await FileTranscriber(client: client) { "key" }.transcribe(fileAt: url)
      _ = try await explicit.transcribe(fileAt: url, apiKey: "key")
    }
    let sent = try bodies.withLock { $0 }.map { raw in try jsonObject(raw)["speech_models"] as? [String] }
    #expect(sent == [["assemblyai-stt-3-7", "universal-2"], ["universal-2"]])
  }

  @Test("a failed status check is retried; the transcription carries on")
  func pollRetry() async throws {
    let polls = Counter()
    let transport = pollingTransport {
      polls.next() == 1
        ? (503, Data())
        : (200, json(["id": "t1", "status": "completed", "text": "Done."]))
    }
    let transcript = try await transcribeScratchFile(through: transport)
    #expect(transcript.text == "Done.")
    #expect(polls.value == 2)
  }

  @Test("a transcript that ends in error throws its message")
  func asyncError() async throws {
    let transport = FakeHTTPTransport { request in
      request.url?.path == "/v2/upload"
        ? (200, json(["upload_url": "https://cdn.example/abc"]))
        : (200, json(["id": "t1", "status": "error", "error": "File has no audio."]))
    }
    await #expect(throws: AsyncTranscriptionError.failed("File has no audio.")) {
      try await transcribeScratchFile(through: transport)
    }
  }

  @Test("a status the reference doesn't list is polled through, not a failure")
  func asyncUnknownStatus() async throws {
    let transport = FakeHTTPTransport { request in
      switch (request.httpMethod, request.url?.path ?? "") {
      case ("POST", "/v2/upload"):
        (200, json(["upload_url": "https://cdn.example/abc"]))

      case ("POST", _):
        (200, json(["id": "t1", "status": "redacting"]))

      default:
        (200, json(["id": "t1", "status": "completed", "text": "Done."]))
      }
    }
    #expect(try await transcribeScratchFile(through: transport).text == "Done.")
  }

  @Test("an HTTP failure carries the API's error sentence")
  func asyncHTTPError() async throws {
    let transport = FakeHTTPTransport { _ in (401, json(["error": "Invalid API key"])) }
    await #expect(throws: AsyncTranscriptionError.http(status: 401, message: "Invalid API key")) {
      try await transcribeScratchFile(through: transport)
    }
  }

  @Test("a failure body in no documented shape, a proxy's HTML, isn't shown to the user")
  func asyncUndocumentedError() async throws {
    let transport = FakeHTTPTransport { _ in (400, Data("<!DOCTYPE html><title>Blocked</title>".utf8)) }
    await #expect(throws: AsyncTranscriptionError.http(status: 400, message: nil)) {
      try await transcribeScratchFile(through: transport)
    }
  }

  @Test("no API key fails before any request")
  func missingKey() async throws {
    let transcriber = FileTranscriber(
      client: AsyncTranscriptionClient(transport: FakeHTTPTransport { _ in (500, Data()) })
    ) { nil }
    await #expect(throws: BlurtError.self) {
      try await transcriber.transcribe(fileAt: URL(filePath: "/nonexistent.m4a"))
    }
  }

  // MARK: - Speaker turns

  private func transcript(_ object: [String: Any]) throws -> AsyncTranscript {
    try JSONDecoder().decode(AsyncTranscript.self, from: json(object))
  }

  @Test("several speakers are written one labelled turn per paragraph")
  func labelledTurns() throws {
    let transcript = try transcript([
      "id": "t", "status": "completed", "text": "Hi. Hello.",
      "utterances": [["speaker": "A", "text": "Hi."], ["speaker": "B", "text": "Hello."]],
    ])
    #expect(FileTranscriber.text(of: transcript) == "Speaker A: Hi.\n\nSpeaker B: Hello.")
  }

  @Test("a single speaker is the plain text, without labels")
  func singleSpeaker() throws {
    let transcript = try transcript([
      "id": "t", "status": "completed", "text": "Just me talking.",
      "utterances": [["speaker": "A", "text": "Just me talking."]],
    ])
    #expect(FileTranscriber.text(of: transcript) == "Just me talking.")
  }

  @Test("file and live transcripts join pauses but start a paragraph when a speaker returns")
  func speakerChanges() throws {
    let file = try transcript([
      "id": "t", "status": "completed",
      "utterances": [
        ["speaker": "A", "text": "Café?"], ["speaker": "A", "text": "Or tea?"],
        ["speaker": "B", "text": "Tea."], ["speaker": "A", "text": "Sure."],
      ],
    ])
    var live = LiveTranscript()
    for (order, utterance) in file.utterances.enumerated() {
      live.apply(LiveTurn(order: order, transcript: utterance.text, isFinal: true, speaker: utterance.speaker))
    }
    #expect(live.text == "Speaker A: Café? Or tea?\n\nSpeaker B: Tea.\n\nSpeaker A: Sure.")
    #expect(FileTranscriber.text(of: file) == live.text)
  }

  // MARK: - Transforms

  @Test("a transform is one gateway chat: its instruction as system, the transcript as user")
  func transformRequest() async throws {
    let transport = FakeHTTPTransport { _ in (200, completion("- Point one")) }
    let reply = try await TranscriptLLM(apiKeyProvider: { "key" }, transport: transport)
      .apply(.keyPoints, to: "Speaker A: We ship Friday.")
    #expect(reply == "- Point one")
    let request = try #require(transport.requests.last)
    #expect(request.url == GatewayChatClient.endpoint)
    let body = try jsonObject(request.httpBody)
    #expect(body["model"] as? String == TranscriptLLM.tier.gatewayModel)
    let messages = try chatMessages(body)
    #expect(messages.first?["role"] == "system")
    #expect(messages.first?["content"] == TranscriptTransform.keyPoints.instruction)
    #expect(messages.last == ["role": "user", "content": "Speaker A: We ship Friday."])
  }

  @Test("a result cut off at max_tokens is kept, and says it was cut short")
  func transformTruncated() async throws {
    let transport = FakeHTTPTransport { _ in (200, completion("- Point one", finishReason: "length")) }
    let reply = try await TranscriptLLM(apiKeyProvider: { "key" }, transport: transport)
      .apply(.keyPoints, to: "Speaker A: We ship Friday.")
    #expect(reply == "- Point one\n\n\(TranscriptLLM.cutShortNote)")
  }

  @Test("every instruction starts from the shared frame; custom carries the user's words")
  func instructions() {
    let all: [TranscriptTransform] = [
      .meetingNotes, .summary, .keyPoints, .actionItems, .namedEntities, .speakerSummary, .speakerQuotes,
      .custom("Make it rhyme."),
    ]
    for transform in all { #expect(transform.instruction.hasPrefix(TranscriptTransform.frame)) }
    #expect(TranscriptTransform.custom("Make it rhyme.").instruction.hasSuffix("Make it rhyme."))
  }
}
