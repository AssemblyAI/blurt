// mutate-not-target: WebSocket lifecycle; the chunk sizing is entangled with the socket phases.

public import Foundation

#if canImport(FoundationNetworking)
  import FoundationNetworking
#endif

/// AssemblyAI's realtime streaming API (v3) over a WebSocket: PCM in, turns
/// out — partial while a turn is being spoken, then final.
///
/// **The repo's one socket, and only for the main window's Record button.**
/// Dictation stays a single HTTP request that answers with one final transcript
/// (AGENTS.md's settled decisions, "No streaming STT"); this never carries a
/// dictation. A recording is a meeting or a call the user watches transcribe
/// as it happens, which is the one thing the realtime API is for.
/// `check-invariants.sh` exempts this file from the socket rule, and no other.
///
/// Everything sent and read is documented: the `/v3/ws` endpoint, the raw key
/// in `Authorization`, the `encoding`, `sample_rate`, `speaker_labels`, and
/// optional `speech_model` query parameters, binary audio of 50–1000 ms a
/// message, the `Begin`, `Turn` and `Termination` messages, and
/// `{"type": "Terminate"}` to end.
public actor RealtimeTranscriber: LiveTranscriptionSession {
  /// Where a session is in its one pass through life, in order. The socket
  /// lives in the phases that have one, so it can't outlive or predate them.
  private enum Phase {
    /// Not started: audio queues in `pending`.
    case idle
    /// Socket up: audio is sent as it gathers.
    case open(URLSessionWebSocketTask)
    /// `finish` is sending the rest and waiting for `Termination`: new audio
    /// is dropped, and a second `finish` waits on the first.
    case finishing(URLSessionWebSocketTask)
    /// Final: the `URLSession` is invalidated by then, and asking it for a
    /// socket raises — so a `start` that loses a race with `cancel` (the
    /// recording's tasks are unstructured) must find it here and open nothing.
    case closed

    var socket: URLSessionWebSocketTask? {
      switch self {
      case .open(let socket), .finishing(let socket):
        socket

      case .idle, .closed:
        nil
      }
    }
  }

  /// One server message — only the fields read. `Turn`'s are flattened into
  /// `turn` and `Error`'s carry their message in `error`; `Begin` and
  /// anything else carry neither.
  struct Event: Decodable {
    enum CodingKeys: String, CodingKey {
      case type
      case turnOrder = "turn_order"
      case transcript
      case endOfTurn = "end_of_turn"
      case speakerLabel = "speaker_label"
      case error
    }

    let type: String
    let turn: RealtimeTurn?
    let error: String?

    init(from decoder: any Decoder) throws {
      let container = try decoder.container(keyedBy: CodingKeys.self)
      type = try container.decode(String.self, forKey: .type)
      switch type {
      case "Turn":
        turn = RealtimeTurn(
          order: try container.decode(Int.self, forKey: .turnOrder),
          transcript: try container.decodeIfPresent(String.self, forKey: .transcript) ?? "",
          isFinal: try container.decodeIfPresent(Bool.self, forKey: .endOfTurn) ?? false,
          speaker: try container.decodeIfPresent(String.self, forKey: .speakerLabel)
        )
        error = nil

      case "Error":
        turn = nil
        error = try container.decodeIfPresent(String.self, forKey: .error)

      default:
        turn = nil
        error = nil
      }
    }
  }

  /// The documented Universal-Streaming endpoint, which `init` defaults to.
  public static let defaultURL = URL(literal: "wss://streaming.assemblyai.com/v3/ws")
  /// The sample rate of the PCM `send` takes — the recorder's output.
  public static let sampleRate = 16_000
  /// The smallest message `send` makes: 100 ms of 16-bit mono, inside the
  /// documented 50–1000 ms window. The recorder hands audio on in this size.
  public static let chunkBytes = sampleRate / 10 * 2
  /// The documented ceiling for one message — 1000 ms. The backlog queued
  /// before the socket opened can be longer, so it is sliced to this.
  static let maximumChunkBytes = sampleRate * 2
  /// The documented floor for one message, which a final flush is padded to.
  static let minimumChunkBytes = sampleRate / 20 * 2
  /// How long `finish` waits for `Termination` before closing anyway.
  static let terminationTimeout: Duration = .seconds(10)

  /// The handshake request: internal so tests can read its query.
  nonisolated let request: URLRequest
  /// Every turn update as it arrives — a turn's partials, then its final.
  /// It exists from `init`, so it can be read before the socket opens, by
  /// whichever of `start` and `finish` comes first. It ends after
  /// `Termination`, or throws if the connection fails; once the session has
  /// closed it is over. One consumer: it is a single stream.
  nonisolated public let turns: AsyncThrowingStream<RealtimeTurn, any Error>
  private let turnFeed: AsyncThrowingStream<RealtimeTurn, any Error>.Continuation
  private let session: URLSession
  /// The session's lifecycle, and its socket while it has one.
  private var phase = Phase.idle
  /// Audio not yet sent. Readable by tests, which check nothing is queued for
  /// a session that has closed.
  private(set) var pending = Data()
  /// Keeps `pending` on whole 16-bit samples whatever sizes `send` is handed:
  /// one odd-length buffer would otherwise shift every later byte off the
  /// sample grid, and the rest of the recording would reach the service as
  /// noise, with no error to say so — the failure `FrameAligner` was written
  /// for on the dictation route.
  private var aligner = FrameAligner()
  /// `finish`'s bound on the wait for `Termination`: `terminationTimeout`,
  /// shorter under test.
  private let terminationWait: Duration
  /// Every `finish` waiting for `Termination` — a list, not one slot, so a
  /// second caller can't overwrite (and so strand) the first.
  private var terminationWaiters: [CheckedContinuation<Void, Never>] = []
  private var didTerminate = false
  /// One decoder for every message: a partial arrives several times a second.
  private let decoder = JSONDecoder()

  /// A transcriber that will authenticate with `apiKey` against `url`; nothing
  /// connects until `start`, or a `finish` with audio queued. Pass
  /// `speechModel` to override `/v3/ws`'s default model (for instance
  /// `"assemblyai-stt-3-7-realtime"` for meeting recordings with live
  /// `speaker_labels`).
  public init(
    apiKey: String, url: URL = RealtimeTranscriber.defaultURL, speechModel: String? = nil, userAgent: String? = nil
  ) {
    self.init(
      apiKey: apiKey,
      url: url,
      speechModel: speechModel,
      userAgent: userAgent,
      terminationWait: Self.terminationTimeout
    )
  }

  /// The public initializer with `finish`'s wait for `Termination` chosen, so
  /// a test can watch it run out without sitting through ten seconds.
  init(apiKey: String, url: URL, speechModel: String?, userAgent: String?, terminationWait: Duration) {
    var components = URLComponents(url: url, resolvingAgainstBaseURL: false)
    var queryItems = [
      URLQueryItem(name: "encoding", value: "pcm_s16le"),
      URLQueryItem(name: "sample_rate", value: String(Self.sampleRate)),
      URLQueryItem(name: "speaker_labels", value: "true"),
    ]
    if let speechModel, !speechModel.isEmpty {
      queryItems.append(URLQueryItem(name: "speech_model", value: speechModel))
    }
    components?.queryItems = queryItems
    var handshake = URLRequest(url: components?.url ?? url)
    // The header, not the `token` query parameter: that is for browsers,
    // which can't set one.
    handshake.authorize(apiKey: apiKey, userAgent: userAgent)
    self.request = handshake
    let (stream, continuation) = AsyncThrowingStream.makeStream(of: RealtimeTurn.self)
    self.turns = stream
    self.turnFeed = continuation
    self.session = URLSession(configuration: .default)
    self.terminationWait = terminationWait
  }

  /// Opens the socket; its turns arrive on `turns`. Does nothing once the
  /// session has moved on — `finish` opened it already, or it has closed
  /// (`cancel` got here first), when `turns` is already over.
  public func start() {
    guard case .idle = phase else {
      return
    }
    open()
  }

  private func open() {
    let socket = session.webSocketTask(with: request)
    phase = .open(socket)
    socket.resume()
    Task { await receive() }
  }

  /// Queues recorded PCM (16 kHz mono S16LE) and sends it once 100 ms has
  /// gathered — whole, as any size in the documented window is valid, so the
  /// recorder's 100 ms hand-offs go out without being re-sliced.
  /// Audio that arrives before `start` has opened the socket waits here, so a
  /// recording's opening words aren't dropped while the connection comes up.
  /// Once the session is finishing or closed, audio is dropped rather than
  /// sent after `Terminate` or queued for a socket that will never take it.
  public func send(_ pcm: Data) async {
    switch phase {
    case .idle:
      pending.append(aligner.align(pcm))

    case .open:
      pending.append(aligner.align(pcm))
      await drainPending(final: false)

    case .finishing, .closed:
      return
    }
  }

  /// Sends what's left, asks the service to end the session, and waits for
  /// `Termination` — which arrives after the last turn's final — then closes.
  /// A session not yet started with audio queued opens the socket itself, so
  /// a `finish` that beats `start` still sends that audio and reads its
  /// turns; one with nothing queued just closes. A second caller waits on
  /// the first's `Termination` rather than asking again.
  public func finish() async {
    if case .idle = phase, !pending.isEmpty {
      open()
    }
    switch phase {
    case .idle, .closed:
      close(error: nil)
      return

    case .finishing:
      await waitForTermination()
      return

    case .open(let socket):
      phase = .finishing(socket)
    }
    await drainPending(final: true)
    await transmit(.string(#"{"type":"Terminate"}"#))
    // Bounded: a service that never answers must not leave the recording
    // stuck finishing. The timeout releases the wait itself — and only when it
    // runs out: a cancelled sleep throws, and that must not release anything.
    let timeout = Task {
      do {
        try await Task.sleep(for: terminationWait)
      } catch {
        return
      }
      self.releaseTerminationWait()
    }
    await waitForTermination()
    timeout.cancel()
    // No `Termination` means the last turn's final may never have arrived, so
    // the turns end with an error a caller can tell from a clean finish. A
    // no-op when the session already closed some other way (a failure,
    // `cancel`): its stream has ended already.
    close(error: didTerminate ? nil : RealtimeError.terminationTimedOut)
  }

  /// Drops the session at once, without waiting for the last turn.
  public func cancel() {
    close(error: nil)
  }

  /// Sends the queue in messages of at most `maximumChunkBytes`: whole while
  /// it fits, as any size in the documented window is valid, so the
  /// recorder's 100 ms hand-offs go out without being re-sliced. Below
  /// `chunkBytes` the rest waits for more — unless `final`, when it goes too,
  /// padded with silence to the 50 ms floor. Always whole samples: `send`
  /// aligns what it queues, and both slice sizes are even.
  private func drainPending(final: Bool) async {
    while pending.count >= Self.chunkBytes || (final && !pending.isEmpty) {
      var chunk: Data
      if pending.count <= Self.maximumChunkBytes {
        chunk = pending
        pending = Data()
      } else {
        chunk = Data(pending.prefix(Self.maximumChunkBytes))
        pending.removeFirst(Self.maximumChunkBytes)
      }
      if chunk.count < Self.minimumChunkBytes {
        chunk.append(Data(count: Self.minimumChunkBytes - chunk.count))
      }
      await transmit(.data(chunk))
    }
  }

  /// Sends one message, dropping a send error: a broken socket surfaces
  /// through `receive()`, which closes the session with the reason.
  /// The completion handler, not the async `send(_:)`, for the same
  /// ThreadSanitizer report `receive()` avoids.
  private func transmit(_ message: URLSessionWebSocketTask.Message) async {
    guard let socket = phase.socket else {
      return
    }
    await withCheckedContinuation { continuation in
      socket.send(message) { _ in continuation.resume() }
    }
  }

  private func releaseTerminationWait() {
    let waiters = terminationWaiters
    terminationWaiters.removeAll()
    for waiter in waiters { waiter.resume() }
  }

  private func waitForTermination() async {
    // Already closed (the socket failed, or `cancel`): no `Termination` is
    // coming, so don't sit out the timeout for one.
    guard case .finishing = phase, !didTerminate else {
      return
    }
    await withCheckedContinuation { terminationWaiters.append($0) }
  }

  private func receive() async {
    while let task = phase.socket {
      let message: URLSessionWebSocketTask.Message
      do {
        // The completion handler under a checked continuation, not the async
        // `receive()`: that bridge's result slot is written on one GCD thread
        // and read on another, which ThreadSanitizer reports as a data race
        // (seen on CI, intermittently).
        message = try await withCheckedThrowingContinuation { continuation in
          task.receive { continuation.resume(with: $0) }
        }
      } catch {
        close(error: didTerminate ? nil : RealtimeError.connection(closeReason(of: task) ?? error.localizedDescription))
        return
      }
      guard case .string(let text) = message, let event = try? decoder.decode(Event.self, from: Data(text.utf8))
      else { continue }
      switch event.type {
      case "Turn":
        if let turn = event.turn { turnFeed.yield(turn) }

      case "Termination":
        didTerminate = true
        releaseTerminationWait()
        turnFeed.finish()

      case "Error":
        // Streaming v3 follows every Error frame with a generic close reason
        // ("See Error message for details"); surface the frame's text before
        // the close overwrites it.
        if let serverError = event.error, !serverError.isEmpty {
          close(error: RealtimeError.connection(serverError))
          return
        }

      default:
        continue
      }
    }
  }

  private func closeReason(of task: URLSessionWebSocketTask) -> String? {
    guard let reason = task.closeReason, let text = String(data: reason, encoding: .utf8), !text.isEmpty else {
      return nil
    }
    return text
  }

  private func close(error: (any Error)?) {
    let socket = phase.socket
    phase = .closed
    pending = Data()
    socket?.cancel(with: .normalClosure, reason: nil)
    // The session is this transcriber's alone; left valid, it leaks with it.
    session.finishTasksAndInvalidate()
    // A no-op once `Termination` has finished it: a stream ends only once.
    turnFeed.finish(throwing: error)
    releaseTerminationWait()
  }

  /// A transcriber dropped without `finish` or `cancel` — the recorder failed
  /// to start, say — still releases its session, which would otherwise leak.
  deinit {
    session.invalidateAndCancel()
  }
}
