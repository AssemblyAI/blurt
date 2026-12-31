public import Foundation

#if canImport(FoundationNetworking)
  public import FoundationNetworking
#endif

/// AssemblyAI's async transcription API: upload a file, submit it, poll until
/// it completes. No length cap of its own worth stating — unlike the dictation
/// API's 120 s streaming route and 20-minute buffered one — which is why a
/// whole recording goes here rather than through dictation.
///
/// Every path, header and field below is one the reference documents:
/// `POST /v2/upload` (raw bytes in, `upload_url` out), `POST /v2/transcript`
/// (`audio_url`, `speaker_labels`, optional `speech_models`),
/// `GET /v2/transcript/{id}` (`status`, `text`, `utterances`, `error`). By
/// default, `speech_models` and language are omitted so callers choose any
/// explicit `speechModels` while leaving language detection enabled.
public struct AsyncTranscriptionClient: Sendable {
  /// Where a transcription has got to, for the caller's progress indicator.
  public enum Phase: Sendable, Equatable {
    /// The file going up, with the share of its bytes sent so far, 0 to 1:
    /// reported as the transport sends them, so a progress bar can fill.
    case uploading(fractionSent: Double)
    /// Uploaded and submitted; the service is transcribing, for however long
    /// that takes — nothing measures it.
    case transcribing
  }

  public static let defaultBaseURL = APIHost.main

  /// How long to wait between status checks. The API's own guidance is a few
  /// seconds; a transcript takes a fraction of the audio's length.
  public static let pollInterval: Duration = .seconds(3)

  /// How many times one request — the upload, the submit, or one status
  /// check — is tried before the transcription is given up on.
  static let pollAttempts = 4

  /// Maximum number of status polls before a stuck job fails cleanly.
  static let maxPollChecks = 1_200

  /// Idle timeout for raw file uploads: resets as bytes move, so even a very
  /// slow connection succeeds while a blackholed socket fails cleanly.
  static let uploadTimeout: TimeInterval = 120
  /// Idle timeout for lightweight status polls.
  static let pollTimeout: TimeInterval = 30

  /// Network failures that never reached the server: nothing was created, so
  /// a retry can't duplicate anything.
  private static let unsentCodes: Set<URLError.Code> = [
    .notConnectedToInternet, .cannotFindHost, .cannotConnectToHost, .dnsLookupFailed,
  ]

  /// Network failures worth one more try: the unsent ones, plus a request
  /// that was cut off or timed out on the way.
  private static let transientCodes: Set<URLError.Code> = unsentCodes.union([
    .timedOut, .networkConnectionLost, .secureConnectionFailed,
  ])

  private let baseURL: URL
  private let transport: any HTTPTransport
  private let userAgent: String?
  private let pollInterval: Duration
  private let speechModels: [String]

  public init(
    baseURL: URL = Self.defaultBaseURL,
    transport: any HTTPTransport = URLSession.shared,
    userAgent: String? = nil,
    pollInterval: Duration = Self.pollInterval,
    speechModels: [String] = []
  ) {
    self.baseURL = baseURL
    self.transport = transport
    self.userAgent = userAgent
    self.pollInterval = pollInterval
    self.speechModels = speechModels
  }

  /// A failure worth one more try: a dropped or unreachable connection, a 5xx,
  /// or a 429. Never a cancellation — `URLSession` answers a cancelled task
  /// with `URLError.cancelled`, and retrying that would keep a Library cancel
  /// waiting through every attempt.
  static func isTransient(_ error: any Error) -> Bool {
    if case AsyncTranscriptionError.http(let status, _) = error {
      return status == 0 || status == 429 || status >= 500
    }
    guard let code = (error as? URLError)?.code else {
      return false
    }
    return transientCodes.contains(code)
  }

  /// A failure the API certainly acted on nothing for: a 429, or a connection
  /// that never reached it. The only retry safe for a non-idempotent POST.
  static func isUnsent(_ error: any Error) -> Bool {
    if case AsyncTranscriptionError.http(status: 429, _) = error {
      return true
    }
    guard let code = (error as? URLError)?.code else {
      return false
    }
    return unsentCodes.contains(code)
  }

  /// Whether `id` is a single safe path component for `GET /v2/transcript/{id}`.
  static func isValidTranscriptID(_ id: String) -> Bool {
    !id.isEmpty && id != "." && id != ".."
      && !id.contains("/") && !id.contains("\\") && !id.contains("?") && !id.contains("#")
  }

  /// Uploads `fileURL`, transcribes it with speaker labels, and returns the
  /// completed transcript. `onPhase` hears each phase as it starts, and the
  /// upload's progress as its bytes go out. Cancelling the calling task stops the polling; the transcript already
  /// submitted runs to completion server-side, which nothing documented stops.
  @preconcurrency
  public func transcribe(
    fileAt fileURL: URL,
    apiKey: String,
    onPhase: @escaping @Sendable (Phase) -> Void = { _ in
      // A caller with no progress to show ignores the phases.
    }
  ) async throws -> AsyncTranscript {
    onPhase(.uploading(fractionSent: 0))
    let audioURL = try await upload(fileAt: fileURL, apiKey: apiKey) { fraction in
      onPhase(.uploading(fractionSent: fraction))
    }
    try Task.checkCancellation()
    onPhase(.transcribing)
    var transcript = try await submit(audioURL: audioURL, apiKey: apiKey)
    var polls = 0
    while true {
      switch transcript.status {
      case .completed:
        return transcript

      case .error:
        throw AsyncTranscriptionError.failed(transcript.error)

      case .queued, .processing:
        guard polls < Self.maxPollChecks else {
          throw AsyncTranscriptionError.failed("Transcription timed out.")
        }
        polls += 1
        try await Task.sleep(for: pollInterval)
        transcript = try await fetch(id: transcript.id, apiKey: apiKey)
      }
    }
  }

  /// `POST /v2/upload`: the file's raw bytes, memory-mapped rather than read
  /// into memory, so an hours-long recording costs address space, not RAM.
  /// `onProgress` hears the share of the bytes sent, from each attempt.
  private func upload(
    fileAt fileURL: URL,
    apiKey: String,
    onProgress: @escaping @Sendable (Double) -> Void
  ) async throws -> URL {
    var request = request(path: "v2/upload", apiKey: apiKey, timeout: Self.uploadTimeout)
    request.httpMethod = "POST"
    request.setValue("application/octet-stream", forHTTPHeaderField: "Content-Type")
    request.httpBody = try Data(contentsOf: fileURL, options: .mappedIfSafe)
    let progress = UploadProgressDelegate(onProgress)
    let response: UploadResponse = try await send(
      request,
      retryingWhen: Self.isTransient,
      delegate: progress
    ) {
      onProgress(0)
    }
    return response.uploadURL
  }

  /// `POST /v2/transcript` with the uploaded file and speaker labels on.
  private func submit(audioURL: URL, apiKey: String) async throws -> AsyncTranscript {
    let request = try URLRequest.jsonPost(
      to: baseURL.appending(path: "v2/transcript"),
      apiKey: apiKey,
      userAgent: userAgent,
      timeout: 60,
      body: TranscriptRequest(audioURL: audioURL, speakerLabels: true, speechModels: speechModels)
    )
    // Retried only when the API certainly created nothing: a submit that may
    // have landed (a timeout, a 5xx) is a second billed transcript if repeated.
    return try await send(request, retryingWhen: Self.isUnsent)
  }

  /// `GET /v2/transcript/{id}`. The transcript keeps running during a network failure.
  private func fetch(id: String, apiKey: String) async throws -> AsyncTranscript {
    guard Self.isValidTranscriptID(id) else {
      throw AsyncTranscriptionError.failed("Invalid transcript identifier.")
    }
    var request = request(path: "v2/transcript/\(id)", apiKey: apiKey, timeout: Self.pollTimeout)
    request.httpMethod = "GET"
    return try await send(request, retryingWhen: Self.isTransient)
  }

  private func request(path: String, apiKey: String, timeout: TimeInterval) -> URLRequest {
    var request = URLRequest(url: baseURL.appending(path: path), timeoutInterval: timeout)
    request.authorize(apiKey: apiKey, userAgent: userAgent)
    return request
  }

  /// Exponential backoff over `pollInterval` (3 s, 6 s, 12 s in production) so
  /// retries survive brief Wi-Fi/cellular drops without slowing fast tests.
  private func retryDelay(forAttempt attempt: Int) -> Duration {
    pollInterval * (1 << (attempt - 1))
  }

  /// Retry transport and HTTP failures under the route's policy. Decode a successful response once.
  private func send<Response: Decodable>(
    _ request: URLRequest,
    retryingWhen shouldRetry: (any Error) -> Bool,
    delegate: (any URLSessionTaskDelegate)? = nil,
    onRetry: () -> Void = {
      // Callers without retryable progress ignore retry resets.
    }
  ) async throws -> Response {
    var attempt = 1
    while true {
      do {
        let (status, data) = try await transport.send(request, delegate: delegate)
        guard (200..<300).contains(status) else {
          // Only documented messages reach the Library's failure page. A proxy's HTML would be noise.
          throw AsyncTranscriptionError.http(status: status, message: ErrorResponse.documentedMessage(in: data))
        }
        return try JSONDecoder().decode(Response.self, from: data)
      } catch let error where attempt < Self.pollAttempts && shouldRetry(error) {
        let delay = retryDelay(forAttempt: attempt)
        attempt += 1
        onRetry()
        try await Task.sleep(for: delay)
      }
    }
  }
}
