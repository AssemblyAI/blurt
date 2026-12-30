import Foundation
import Network
import Synchronization

/// Self-contained loopback WebSocket + HTTP server for `KeyboardResumeProbe`.
/// Runs inside the XCUITest runner on `127.0.0.1` so `BlurtKeyboard` executes
/// its real WebKit capture, `AssemblyAITranscriber`, WebSocket preview,
/// buffered HTTP fallback, App Group queue, and field insertion end to end.
final class MockDictationServer: Sendable {
  struct Script: Sendable {
    let text: String
    let preview: String
    let delaySeconds: Double
    /// When set, closes the WebSocket with this RFC 6455 close code instead of
    /// returning `session.result`, exercising buffered HTTP fallback recovery.
    let closeWebSocketCode: UInt16?
    let httpFallbackText: String?

    init(
      text: String,
      preview: String? = nil,
      delaySeconds: Double = 0,
      closeWebSocketCode: UInt16? = nil,
      httpFallbackText: String? = nil
    ) {
      self.text = text
      self.preview = preview ?? text
      self.delaySeconds = delaySeconds
      self.closeWebSocketCode = closeWebSocketCode
      self.httpFallbackText = httpFallbackText
    }
  }

  private struct State {
    var scripts: [Script]
    var wsCount = 0
    var httpFallbackCount = 0
    var pendingFallbackTexts: [String] = []
  }

  final class WebSocketSession: @unchecked Sendable {
    let script: Script
    var began = false
    var terminated = false

    init(script: Script) {
      self.script = script
    }
  }

  struct ClientFrame {
    let opcode: UInt8
    let payload: Data
  }

  let queue = DispatchQueue(label: "MockDictationServer")
  private let listener: NWListener
  private let state: Mutex<State>

  var origin: String { "http://127.0.0.1:\(listener.port?.rawValue ?? 0)" }
  var wsRequestCount: Int { state.withLock { $0.wsCount } }
  var httpFallbackCount: Int { state.withLock { $0.httpFallbackCount } }

  private init(listener: NWListener, scripts: [Script]) {
    self.listener = listener
    self.state = Mutex(State(scripts: scripts))
  }

  static func start(scripts: [Script]) throws -> MockDictationServer {
    let params = NWParameters.tcp
    params.requiredLocalEndpoint = NWEndpoint.hostPort(host: "127.0.0.1", port: .any)
    let tcpListener = try NWListener(using: params)
    let server = MockDictationServer(listener: tcpListener, scripts: scripts)
    let ready = DispatchSemaphore(value: 0)
    let signaled = Mutex(false)
    tcpListener.stateUpdateHandler = { listenerState in
      if case .ready = listenerState {
        let shouldSignal = signaled.withLock { flag -> Bool in
          if flag {
            return false
          }
          flag = true
          return true
        }
        if shouldSignal { ready.signal() }
      }
    }
    tcpListener.newConnectionHandler = { [weak server] connection in
      server?.handle(connection)
    }
    tcpListener.start(queue: server.queue)
    _ = ready.wait(timeout: .now() + 5)
    return server
  }

  func stop() {
    listener.cancel()
  }

  func nextScript() -> Script {
    state.withLock { current in
      current.wsCount += 1
      let script = current.scripts.isEmpty ? Script(text: "Dictated text.") : current.scripts.removeFirst()
      if let fallback = script.httpFallbackText {
        current.pendingFallbackTexts.append(fallback)
      }
      return script
    }
  }

  private func nextFallbackText() -> String {
    state.withLock { current in
      current.httpFallbackCount += 1
      return current.pendingFallbackTexts.isEmpty ? "Fallback text." : current.pendingFallbackTexts.removeFirst()
    }
  }

  private func handle(_ connection: NWConnection) {
    connection.start(queue: queue)
    readHTTPHeader(on: connection, buffer: Data())
  }

  private func readHTTPHeader(on connection: NWConnection, buffer: Data) {
    connection.receive(minimumIncompleteLength: 1, maximumLength: 65_536) { [weak self] data, _, isComplete, error in
      guard let self, error == nil else {
        connection.cancel()
        return
      }
      var buf = buffer
      if let data { buf.append(data) }
      routeHTTPHeader(buf, isComplete: isComplete, on: connection)
    }
  }

  private func routeHTTPHeader(_ buf: Data, isComplete: Bool, on connection: NWConnection) {
    let delimiter = Data("\r\n\r\n".utf8)
    guard let range = buf.range(of: delimiter) else {
      if isComplete {
        connection.cancel()
      } else {
        readHTTPHeader(on: connection, buffer: buf)
      }
      return
    }
    let headData = buf[..<range.lowerBound]
    let remainder = Data(buf[range.upperBound...])
    guard let head = String(data: headData, encoding: .utf8) else {
      connection.cancel()
      return
    }
    let lines = head.components(separatedBy: "\r\n")
    let requestLine = lines.first ?? ""
    var headers: [String: String] = [:]
    for line in lines.dropFirst() {
      if let colon = line.firstIndex(of: ":") {
        let name = line[..<colon].trimmingCharacters(in: .whitespaces).lowercased()
        let value = line[line.index(after: colon)...].trimmingCharacters(in: .whitespaces)
        headers[name] = value
      }
    }
    if headers["upgrade"]?.lowercased() == "websocket", let key = headers["sec-websocket-key"] {
      upgradeWebSocket(on: connection, key: key, initialBuffer: remainder)
    } else if requestLine.hasPrefix("POST ") {
      let contentLength = headers["content-length"].flatMap(Int.init)
      drainPostBodyAndRespond(on: connection, received: remainder, contentLength: contentLength)
    } else {
      let response = "HTTP/1.1 200 OK\r\nContent-Length: 0\r\nConnection: close\r\n\r\n"
      connection.send(
        content: Data(response.utf8),
        completion: .contentProcessed { _ in connection.cancel() }
      )
    }
  }

  private func drainPostBodyAndRespond(on connection: NWConnection, received: Data, contentLength: Int?) {
    if let contentLength, received.count >= contentLength {
      sendJSONResponse(on: connection, text: nextFallbackText())
      return
    }
    if contentLength == nil, received.contains(Data("0\r\n\r\n".utf8)) {
      sendJSONResponse(on: connection, text: nextFallbackText())
      return
    }
    connection.receive(minimumIncompleteLength: 1, maximumLength: 65_536) { [weak self] data, _, isComplete, error in
      guard let self, error == nil else {
        connection.cancel()
        return
      }
      var buf = received
      if let data { buf.append(data) }
      if isComplete {
        sendJSONResponse(on: connection, text: nextFallbackText())
      } else {
        drainPostBodyAndRespond(on: connection, received: buf, contentLength: contentLength)
      }
    }
  }

  private func sendJSONResponse(on connection: NWConnection, text: String) {
    let payload = (try? JSONEncoder().encode(["text": text, "llm_response": text])) ?? Data()
    let header =
      "HTTP/1.1 200 OK\r\nContent-Type: application/json\r\nContent-Length: \(payload.count)\r\nConnection: close\r\n\r\n"
    var bytes = Data(header.utf8)
    bytes.append(payload)
    connection.send(content: bytes, completion: .contentProcessed { _ in connection.cancel() })
  }
}
