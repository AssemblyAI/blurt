import Foundation
import Testing

@testable import AssemblyAI
@testable import BlurtAssemblyAI
@testable import BlurtEngine

@Suite("AssemblyAISpeechSynthesizer")
struct AssemblyAISpeechSynthesizerTests {
  private func synthesizer(_ transport: FakeSpeechTransport, key: String? = "raw-key") -> AssemblyAISpeechSynthesizer {
    AssemblyAISpeechSynthesizer(apiKeyProvider: { key }, transport: transport)
  }

  @Test("posts the documented JSON to the US host's /v1/speech, with the raw key")
  func request() throws {
    let request = try SpeechClient().request(for: "Hi there.", voiceID: "aai-sara", apiKey: "raw-key")
    #expect(request.url?.absoluteString == "https://tts.us.assemblyai.com/v1/speech")
    #expect(request.httpMethod == "POST")
    #expect(request.value(forHTTPHeaderField: "Authorization") == "raw-key")
    #expect(request.value(forHTTPHeaderField: "Content-Type") == "application/json")
    #expect(request.timeoutInterval == SpeechClient.timeout)
    let fields = try jsonObject(request.httpBody)
    #expect(fields["text"] as? String == "Hi there.")
    #expect(fields["voice_id"] as? String == "aai-sara")
    #expect(fields["sample_rate"] as? Int == 24_000)
    #expect(fields["encoding"] as? String == "pcm_s16le")
    // Nothing undocumented, and not the retired bare `voice`.
    #expect(Set(fields.keys) == ["text", "voice_id", "sample_rate", "encoding"])
  }

  @Test("the SDK names a model only when asked; Blurt's reads name AssemblyAI-TTS-1.1")
  func modelID() async throws {
    let named = try SpeechClient(modelID: "assemblyai-tts-1").request(for: "Hi.", voiceID: "aai-sara", apiKey: "k")
    #expect(try jsonObject(named.httpBody)["model_id"] as? String == "assemblyai-tts-1")
    let blank = try SpeechClient(modelID: " ").request(for: "Hi.", voiceID: "aai-sara", apiKey: "k")
    #expect(try jsonObject(blank.httpBody)["model_id"] == nil)

    let transport = FakeSpeechTransport { _ in (200, [Data([1, 0])]) }
    for try await _ in synthesizer(transport).speech(for: "Read this.", voiceID: "aai-titus") {
      // Only the request is checked; the audio is drained so it is sent.
    }
    let fields = try jsonObject(transport.requests.first?.httpBody)
    #expect(fields["model_id"] as? String == "assemblyai-tts-1-1")
    #expect(Set(fields.keys) == ["text", "voice_id", "sample_rate", "encoding", "model_id"])
  }

  @Test("streams the response body's audio in order")
  func streams() async throws {
    let transport = FakeSpeechTransport { _ in (200, [Data([1, 0, 2, 0]), Data([3, 0])]) }
    var chunks: [Data] = []
    for try await chunk in synthesizer(transport).speech(for: "Read this.", voiceID: "aai-titus") {
      chunks.append(chunk)
    }
    #expect(chunks == [Data([1, 0, 2, 0]), Data([3, 0])])
    #expect(transport.spoken == ["Read this."])
    #expect(try jsonObject(transport.requests.first?.httpBody)["voice_id"] as? String == "aai-titus")
  }

  @Test("any 2xx is audio, not a failure")
  func anySuccessStatus() async throws {
    let transport = FakeSpeechTransport { _ in (201, [Data([1, 0])]) }
    var audio = Data()
    for try await chunk in synthesizer(transport).speech(for: "Read this.") { audio.append(chunk) }
    #expect(audio == Data([1, 0]))
  }

  @Test("no voice, or one the service doesn't list, is sent as the default voice", arguments: [nil, "aai-gone"])
  func defaultVoice(voiceID: String?) async throws {
    let transport = FakeSpeechTransport { _ in (200, [Data([1, 0])]) }
    var chunks = 0
    for try await _ in synthesizer(transport).speech(for: "Read this.", voiceID: voiceID) { chunks += 1 }
    #expect(chunks == 1)
    #expect(try jsonObject(transport.requests.first?.httpBody)["voice_id"] as? String == "aai-jane")
  }

  @Test("a sample split across network reads is carried over whole")
  func carriesOddBytes() async throws {
    let transport = FakeSpeechTransport { _ in (200, [Data([1]), Data([0, 2, 0, 3]), Data([0])]) }
    var audio = Data()
    for try await chunk in synthesizer(transport).speech(for: "Read this.") {
      #expect(chunk.count.isMultiple(of: 2))
      audio.append(chunk)
    }
    #expect(audio == Data([1, 0, 2, 0, 3, 0]))
  }

  @Test("a failed request reports the body's code and message, or the bare status")
  func failures() async {
    let refused = FakeSpeechTransport { _ in
      (401, [Data(#"{"code":"unauthorized","message":"Invalid API key"}"#.utf8)])
    }
    await #expect(throws: SpeechSynthesisError.server("(unauthorized) Invalid API key")) {
      for try await _ in synthesizer(refused).speech(for: "Read this.") {
        // Drained for how the stream ends; its elements don't matter.
      }
    }
    #expect(SpeechClient.failure(status: 502, body: Data("<html>".utf8)) == "HTTP 502")
  }

  @Test("a missing key fails before any request, and blank text makes none")
  func noRequest() async throws {
    let transport = FakeSpeechTransport()
    await #expect(throws: BlurtError.self) {
      for try await _ in synthesizer(transport, key: nil).speech(for: "Hello there.") {
        // Drained for how the stream ends; its elements don't matter.
      }
    }
    var chunks = 0
    for try await _ in synthesizer(transport).speech(for: "   ") { chunks += 1 }
    #expect(chunks == 0)
    #expect(transport.requests.isEmpty)
  }
}
