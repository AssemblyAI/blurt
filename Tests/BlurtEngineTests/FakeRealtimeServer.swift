import Foundation
import Network
import Synchronization
import Testing

@testable import AssemblyAI

/// A one-connection WebSocket server playing the realtime API's part: it
/// records the handshake and every binary message, answers the first audio
/// with a partial and a final turn, and answers Terminate with Termination.
final class FakeRealtimeServer: Sendable {
  enum Behavior: Sendable {
    case normal
    case preview
    case previewFailure(Int)
    /// Preview session that ignores `session.terminate` and never sends `session.result`.
    case previewStallsOnTerminate
    /// Preview session emitting unknown/non-fatal events with unusual field types before `session.result`.
    case previewLenientEvents
    /// Preview session returning a malformed `session.result` payload.
    case previewMalformedResult
    /// Preview session that closes the transport without sending `session.result`
    /// (as can happen after iOS suspends the extension during a screen lock).
    case previewClosesTransport(NWProtocolWebSocket.CloseCode)
    case errorFrame(message: String, closeReason: String)
    /// Turns as `normal`, but `Terminate` is never answered: a service that
    /// goes quiet at the end.
    case ignoresTerminate
    /// Accepts TCP connections and never replies — simulates a blackholed
    /// network or dead cell tower where handshakes stall indefinitely.
    case blackhole
    /// Emits `session.begin` and one partial turn, then abruptly cancels the
    /// raw TCP connection with no WebSocket close frame (Wi-Fi/cell drop).
    case abruptDropAfterPreview
    /// Emits one realtime meeting turn, then abruptly kills the raw TCP socket
    /// mid-recording without sending `Termination`.
    case abruptDropAfterTurn
  }

  private struct Log {
    var authorization: String?
    var config: Data?
    var chunkSizes: [Int] = []
    var terminated = false
  }

  /// The handshake's headers land here before the server object exists:
  /// the handler has to be on the options before they go into the parameters.
  private final class Recorder: Sendable {
    let log = Mutex(Log())
  }

  private let listener: NWListener
  private let recorder: Recorder
  private let behavior: Behavior
  private let queue = DispatchQueue(label: "FakeRealtimeServer")
  private let connections = Mutex<[NWConnection]>([])

  var url: URL { URL(string: "ws://127.0.0.1:\(listener.port?.rawValue ?? 0)/v3/ws") ?? URL(filePath: "/") }
  var authorization: String? { recorder.log.withLock { $0.authorization } }
  var config: Data? { recorder.log.withLock { $0.config } }
  var chunkSizes: [Int] { recorder.log.withLock { $0.chunkSizes } }
  var terminated: Bool { recorder.log.withLock { $0.terminated } }

  private init(listener: NWListener, recorder: Recorder, behavior: Behavior) {
    self.listener = listener
    self.recorder = recorder
    self.behavior = behavior
  }

  static func start(behavior: Behavior = .normal) async throws -> FakeRealtimeServer {
    let handshakeRecorder = Recorder()
    let handshakeQueue = DispatchQueue(label: "FakeRealtimeServer.handshake")
    let websocket = NWProtocolWebSocket.Options()
    websocket.setClientRequestHandler(handshakeQueue) { subprotocols, headers in
      handshakeRecorder.log.withLock { entry in
        entry.authorization = headers.first { $0.name.lowercased() == "authorization" }?.value
      }
      return NWProtocolWebSocket.Response(status: .accept, subprotocol: subprotocols.first)
    }
    let parameters = NWParameters.tcp
    if case .blackhole = behavior {
      // Plain TCP listener with no WebSocket upgrade answer: handshake hangs.
    } else {
      parameters.defaultProtocolStack.applicationProtocols.insert(websocket, at: 0)
    }
    parameters.requiredLocalEndpoint = NWEndpoint.hostPort(host: "127.0.0.1", port: .any)
    let server = FakeRealtimeServer(
      listener: try NWListener(using: parameters), recorder: handshakeRecorder, behavior: behavior
    )
    server.listener.newConnectionHandler = { [weak server] connection in server?.serve(connection) }
    await withCheckedContinuation { (ready: CheckedContinuation<Void, Never>) in
      let resumed = Mutex(false)
      server.listener.stateUpdateHandler = { state in
        guard case .ready = state,
          !resumed.withLock({ flag in
            let was = flag
            flag = true
            return was
          })
        else {
          return
        }
        ready.resume()
      }
      server.listener.start(queue: server.queue)
    }
    return server
  }

  func stop() {
    listener.cancel()
    let active = connections.withLock { list -> [NWConnection] in
      defer { list.removeAll() }
      return list
    }
    for connection in active { connection.cancel() }
  }

  private func serve(_ connection: NWConnection) {
    connections.withLock { $0.append(connection) }
    connection.start(queue: queue)
    if case .blackhole = behavior {
      return
    }
    receive(on: connection)
  }

  private func receive(on connection: NWConnection) {
    connection.receiveMessage { [weak self] data, context, _, error in
      guard let self, error == nil, let data else {
        return
      }
      let metadata =
        context?.protocolMetadata(definition: NWProtocolWebSocket.definition) as? NWProtocolWebSocket.Metadata
      switch metadata?.opcode {
      case .binary:
        let first = recorder.log.withLock { entry in
          entry.chunkSizes.append(data.count)
          return entry.chunkSizes.count == 1
        }
        if first { respondToFirstAudio(on: connection) }

      case .text:
        handleTextMessage(data, on: connection)

      default:
        break
      }
      receive(on: connection)
    }
  }

  private func handleTextMessage(_ data: Data, on connection: NWConnection) {
    let text = String(data: data, encoding: .utf8) ?? ""
    if text.contains("Terminate") {
      recorder.log.withLock { $0.terminated = true }
      if case .ignoresTerminate = behavior {
        return
      }
      send(#"{"type":"Termination","audio_duration_seconds":0.3,"session_duration_seconds":1}"#, on: connection)
      return
    }
    guard text.contains("session.terminate") else {
      recorder.log.withLock { $0.config = data }
      return
    }
    recorder.log.withLock { $0.terminated = true }
    switch behavior {
    case .preview, .previewLenientEvents:
      send(#"{"type":"session.result","text":"raw","llm_response":"Clean."}"#, on: connection)

    case .previewMalformedResult:
      send(#"{"type":"session.result","unexpected":123}"#, on: connection)

    case .previewStallsOnTerminate, .previewClosesTransport, .normal, .previewFailure, .errorFrame, .ignoresTerminate,
      .blackhole, .abruptDropAfterPreview, .abruptDropAfterTurn:
      break
    }
  }

  private func respondToFirstAudio(on connection: NWConnection) {
    if respondToPreviewAudio(on: connection) {
      return
    }
    switch behavior {
    case .normal, .ignoresTerminate:
      send(
        #"{"type":"Turn","turn_order":0,"transcript":"hello","end_of_turn":false,"speaker_label":"A"}"#,
        on: connection
      )
      send(
        #"{"type":"Turn","turn_order":0,"transcript":"Hello.","end_of_turn":true,"speaker_label":"A"}"#,
        on: connection
      )

    case let .errorFrame(message, closeReason):
      if let payload = try? JSONEncoder().encode(["type": "Error", "error": message]),
        let text = String(data: payload, encoding: .utf8)
      {
        send(text, on: connection)
      }
      close(reason: closeReason, on: connection)

    case .abruptDropAfterTurn:
      send(
        #"{"type":"Turn","turn_order":0,"transcript":"Before drop.","end_of_turn":true,"speaker_label":"A"}"#,
        on: connection
      )
      queue.asyncAfter(deadline: .now() + .milliseconds(30)) { connection.cancel() }

    case .blackhole, .preview, .previewFailure, .previewStallsOnTerminate, .previewClosesTransport,
      .previewLenientEvents, .previewMalformedResult, .abruptDropAfterPreview:
      break
    }
  }

  private func respondToPreviewAudio(on connection: NWConnection) -> Bool {
    switch behavior {
    case .preview:
      send(#"{"type":"session.begin"}"#, on: connection)
      send(#"{"type":"session.turn","turn_order":0,"transcript":"meat"}"#, on: connection)
      send(#"{"type":"session.turn","turn_order":0,"transcript":"Meet me"}"#, on: connection)
      send(#"{"type":"session.turn","turn_order":1,"transcript":"on Friday."}"#, on: connection)
      send(#"{"type":"session.warning","warning_code":4103}"#, on: connection)

    case .previewFailure(let code):
      send(#"{"type":"session.error","fatal":true,"error_code":\#(code)}"#, on: connection)

    case .previewStallsOnTerminate:
      send(#"{"type":"session.begin"}"#, on: connection)
      send(#"{"type":"session.turn","turn_order":0,"transcript":"Waiting"}"#, on: connection)

    case .previewLenientEvents:
      send(#"{"type":"session.future","turn_order":"not-an-int","warning_code":"oops"}"#, on: connection)
      send(#"{"type":"session.error","error_code":"non_fatal_string"}"#, on: connection)
      send(#"{"type":"session.error","fatal":false,"error_code":"42"}"#, on: connection)
      send(#"{"type":"session.turn","turn_order":0,"transcript":"Still works"}"#, on: connection)

    case .previewMalformedResult:
      send(#"{"type":"session.begin"}"#, on: connection)

    case .abruptDropAfterPreview:
      send(#"{"type":"session.begin"}"#, on: connection)
      send(#"{"type":"session.turn","turn_order":0,"transcript":"Half spoken"}"#, on: connection)
      queue.asyncAfter(deadline: .now() + .milliseconds(30)) { connection.cancel() }

    case .previewClosesTransport(let code):
      send(#"{"type":"session.begin"}"#, on: connection)
      let metadata = NWProtocolWebSocket.Metadata(opcode: .close)
      metadata.closeCode = code
      let context = NWConnection.ContentContext(identifier: "close", metadata: [metadata])
      connection.send(
        content: Data(),
        contentContext: context,
        isComplete: true,
        completion: .contentProcessed { _ in
          connection.cancel()
        }
      )

    case .normal, .ignoresTerminate, .errorFrame, .abruptDropAfterTurn, .blackhole:
      return false
    }
    return true
  }

  private func send(_ text: String, on connection: NWConnection) {
    let metadata = NWProtocolWebSocket.Metadata(opcode: .text)
    let context = NWConnection.ContentContext(identifier: "text", metadata: [metadata])
    connection.send(content: Data(text.utf8), contentContext: context, isComplete: true, completion: .idempotent)
  }

  private func close(reason: String, on connection: NWConnection) {
    let metadata = NWProtocolWebSocket.Metadata(opcode: .close)
    metadata.closeCode = .applicationCode(3_006)
    let context = NWConnection.ContentContext(identifier: "close", metadata: [metadata])
    connection.send(content: Data(reason.utf8), contentContext: context, isComplete: true, completion: .idempotent)
  }
}
