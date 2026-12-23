public import Foundation

#if canImport(FoundationNetworking)
  import FoundationNetworking
#endif

#if canImport(os)
  import os
#endif

extension DictationClient {
  private struct PreviewInterrupted: Error {}

  private struct PreviewEvent: Decodable {
    let type: String
    let transcript: String?
    let turnOrder: Int?
    let warningCode: Int?
  }

  private struct PreviewError: Decodable {
    let errorCode: Int
    let fatal: Bool
  }

  private static func readPreview(
    _ socket: URLSessionWebSocketTask, preview: @Sendable (String) async -> Void
  ) async throws -> DictationResponse {
    let decoder = JSONDecoder()
    decoder.keyDecodingStrategy = .convertFromSnakeCase
    var turns: [Int: String] = [:]
    while true {
      let data = try await receivePreview(socket)
      let event = try decoder.decode(PreviewEvent.self, from: data)
      switch event.type {
      case "session.turn":
        guard let order = event.turnOrder, let text = event.transcript, turns[order] != text else { continue }
        turns[order] = text
        await preview(turns.keys.sorted().compactMap { turns[$0] }.filter { !$0.isEmpty }.joined(separator: " "))

      case "session.warning" where event.warningCode == 4_103:
        await preview("")

      case "session.result":
        return try JSONDecoder().decode(DictationResponse.self, from: data)

      case "session.error":
        let failure = try decoder.decode(PreviewError.self, from: data)
        if failure.fatal { throw previewFailure(failure.errorCode) }

      case "session.termination":
        throw AssemblyAIError.malformedResponse

      default:
        continue
      }
    }
  }

  private static func receivePreview(_ socket: URLSessionWebSocketTask) async throws -> Data {
    switch try await socket.receiveMessage() {
    case .string(let text):
      Data(text.utf8)

    case .data(let bytes):
      bytes

    @unknown default:
      throw AssemblyAIError.malformedResponse
    }
  }

  private static func previewFailure(_ code: Int) -> any Error {
    switch code {
    case 1_008:
      AssemblyAIError.http(status: 401, message: nil)

    case 3_007:
      AssemblyAIError.recordingTooLarge

    case 1_006, 1_011, 1_012, 1_013:
      PreviewInterrupted()

    default:
      AssemblyAIError.malformedResponse
    }
  }

  /// One socket carries the recording, revisable display text and the final
  /// dictation. Only an interrupted session without a result uses HTTP.
  @preconcurrency
  public func transcribeWithPreview(
    frames: AsyncStream<Data>,
    config: DictationConfig,
    apiKey: String,
    preview: @escaping @Sendable (String) async -> Void
  ) async throws -> DictationResponse {
    let request = try previewRequest(apiKey: apiKey)
    let (liveFrames, feed) = AsyncStream.makeStream(of: Data.self)
    async let recording = Self.relay(frames, to: feed, keepingAtMost: bufferedAudioByteCap, log: log)
    let session = transport as? URLSession ?? .shared
    let socket = session.webSocketTask(with: request)
    let progress = UploadProgress()
    let result: DictationResponse
    do {
      let round = try await Self.timed {
        try await withTaskCancellationHandler {
          socket.resume()
          return try await runPreview(
            socket, frames: liveFrames, config: config, progress: progress, preview: preview
          )
        } onCancel: {
          socket.cancel(with: .goingAway, reason: nil)
        }
      }
      result = round.value
      let audioMs = Self.durationMs(ofPCMBytes: progress.audioBytes, rate: config.sampleRate)
      let postSpeechMs = progress.lastFrameAt.map { (round.finished - $0).dictationMilliseconds }
      log.info(
        """
        dictation preview round-trip audioMs=\(audioMs, privacy: .public) \
        postSpeechMs=\(postSpeechMs ?? -1, format: .fixed(precision: 0), privacy: .public) \
        wallMs=\(round.elapsedMs, format: .fixed(precision: 0), privacy: .public)
        """
      )
    } catch is PreviewInterrupted {
      // Stop queuing frames to the failed socket, but keep draining the mic.
      try Task.checkCancellation()
      feed.finish()
      await preview("")
      let audio = await recording
      try Task.checkCancellation()
      if let audio, audio.count < minimumAudioBytes { throw AssemblyAIError.audioTooShort }
      let data = try await sendBuffered(
        audio,
        config: JSONEncoder().encode(config),
        apiKey: apiKey,
        boundary: "dictation-\(UUID().uuidString)",
        sampleRate: config.sampleRate
      )
      result = try JSONDecoder().decode(DictationResponse.self, from: data)
    }
    logServerMetrics(result)
    return result
  }

  func previewRequest(apiKey: String) throws -> URLRequest {
    var url = URLComponents(url: baseURL.appending(path: "v1/transcribe/preview"), resolvingAgainstBaseURL: false)
    if url?.scheme == "https" {
      url?.scheme = "wss"
    } else if url?.scheme != "ws" || url?.host != "127.0.0.1" {
      throw URLError(.badURL)
    }
    guard let endpoint = url?.url else { throw URLError(.badURL) }
    var request = URLRequest(url: endpoint)
    request.authorize(apiKey: apiKey, userAgent: userAgent)
    return request
  }

  private func runPreview(
    _ socket: URLSessionWebSocketTask,
    frames: AsyncStream<Data>,
    config: DictationConfig,
    progress: UploadProgress,
    preview: @escaping @Sendable (String) async -> Void
  ) async throws -> DictationResponse {
    var settings = config
    settings.includesPreview = true
    guard let message = String(data: try JSONEncoder().encode(settings), encoding: .utf8) else {
      throw AssemblyAIError.malformedResponse
    }
    return try await withThrowingTaskGroup(of: DictationResponse?.self) { group in
      // Cancel the other half before the group waits for it. The reader
      // can fail while the microphone is still feeding the writer.
      defer {
        group.cancelAll()
        socket.cancel(with: .normalClosure, reason: nil)
      }
      do {
        try await socket.sendMessage(.string(message))
        group.addTask {
          try await sendAudio(frames, sampleRate: config.sampleRate, progress: progress, to: socket)
          return nil
        }
        group.addTask { try await Self.readPreview(socket, preview: preview) }
        for try await result in group {
          if let result {
            return result
          }
        }
        throw AssemblyAIError.malformedResponse
      } catch  where error is URLError || error is POSIXError {
        try Task.checkCancellation()
        if let status = (socket.response as? HTTPURLResponse)?.statusCode, status >= 400 {
          throw AssemblyAIError.http(status: status, message: nil)
        }
        // URLSession reports .invalid when the network drops without
        // a close frame (abnormal closure, 1006).
        let code = socket.closeCode
        throw Self.previewFailure(code == .invalid ? 1_006 : code.rawValue)
      }
    }
  }

  private func sendAudio(
    _ frames: AsyncStream<Data>,
    sampleRate: Int,
    progress: UploadProgress,
    to socket: URLSessionWebSocketTask
  ) async throws {
    let size = sampleRate / 10 * FrameAligner.bytesPerFrame
    guard size > 0 else { throw AssemblyAIError.malformedResponse }
    var pending = Data(capacity: size * 2)
    var offset = 0
    var count = 0
    for await frame in frames {
      count += frame.count
      progress.recordFrame(bytes: frame.count)
      pending.append(frame)
      while pending.count - offset >= size {
        let packet = Data(pending[offset..<(offset + size)])
        offset += size
        try await socket.sendMessage(.data(packet))
      }
      if offset > 0 {
        if offset == pending.count {
          pending.removeAll(keepingCapacity: true)
          offset = 0
        } else if offset >= size {
          pending.removeSubrange(0..<offset)
          offset = 0
        }
      }
    }
    try Task.checkCancellation()
    guard count >= minimumAudioBytes else { throw AssemblyAIError.audioTooShort }
    let remaining = pending.count - offset
    if remaining > 0 {
      var tail = Data(pending[offset...])
      // Pad only the last packet to the 50 ms minimum. The fallback uses the original PCM.
      if tail.count < size / 2 { tail.append(Data(count: size / 2 - tail.count)) }
      try await socket.sendMessage(.data(tail))
    }
    try await socket.sendMessage(.string(#"{"type":"session.terminate"}"#))
  }
}
