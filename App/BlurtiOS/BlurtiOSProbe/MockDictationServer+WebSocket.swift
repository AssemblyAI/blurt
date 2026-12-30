import CryptoKit
import Foundation
import Network

extension MockDictationServer {
  private static func parseClientFrame(from buffer: inout Data) -> ClientFrame? {
    guard buffer.count >= 2 else {
      return nil
    }
    let b0 = buffer[buffer.startIndex]
    let b1 = buffer[buffer.index(after: buffer.startIndex)]
    let opcode = b0 & 0x0F
    let masked = (b1 & 0x80) != 0
    guard let (length, offset) = parseFrameLength(b1: b1, buffer: buffer) else {
      return nil
    }
    let maskLength = masked ? 4 : 0
    let total = offset + maskLength + length
    guard buffer.count >= total else {
      return nil
    }
    var payload = Data(buffer[(buffer.startIndex + offset + maskLength)..<(buffer.startIndex + total)])
    if masked {
      let maskStart = buffer.startIndex + offset
      let mask = [
        buffer[maskStart],
        buffer[maskStart + 1],
        buffer[maskStart + 2],
        buffer[maskStart + 3],
      ]
      for i in 0..<payload.count {
        payload[i] ^= mask[i % 4]
      }
    }
    buffer.removeFirst(total)
    return ClientFrame(opcode: opcode, payload: payload)
  }

  private static func parseFrameLength(b1: UInt8, buffer: Data) -> (Int, Int)? {
    let raw = b1 & 0x7F
    if raw < 126 {
      return (Int(raw), 2)
    }
    if raw == 126 {
      guard buffer.count >= 4 else {
        return nil
      }
      let len = Int(buffer[buffer.startIndex + 2]) << 8 | Int(buffer[buffer.startIndex + 3])
      return (len, 4)
    }
    guard buffer.count >= 10 else {
      return nil
    }
    var len: UInt64 = 0
    for i in 0..<8 {
      len = (len << 8) | UInt64(buffer[buffer.startIndex + 2 + i])
    }
    return (Int(len), 10)
  }

  private static func encodeServerFrame(opcode: UInt8, payload: Data) -> Data {
    var frame = Data([0x80 | opcode])
    let len = payload.count
    if len < 126 {
      frame.append(UInt8(len))
    } else if len <= Int(UInt16.max) {
      frame.append(126)
      frame.append(UInt8((len >> 8) & 0xFF))
      frame.append(UInt8(len & 0xFF))
    } else {
      frame.append(127)
      let len64 = UInt64(len)
      for shift in stride(from: 56, through: 0, by: -8) {
        frame.append(UInt8((len64 >> shift) & 0xFF))
      }
    }
    frame.append(payload)
    return frame
  }

  private static func turnJSON(transcript: String) -> String {
    let obj: [String: Any] = ["type": "session.turn", "turn_order": 0, "transcript": transcript]
    let data = (try? JSONSerialization.data(withJSONObject: obj)) ?? Data()
    return String(data: data, encoding: .utf8) ?? #"{"type":"session.turn","turn_order":0,"transcript":""}"#
  }

  private static func resultJSON(text: String) -> String {
    let obj: [String: Any] = ["type": "session.result", "text": text, "llm_response": text]
    let data = (try? JSONSerialization.data(withJSONObject: obj)) ?? Data()
    return String(data: data, encoding: .utf8) ?? #"{"type":"session.result","text":"","llm_response":""}"#
  }

  func upgradeWebSocket(on connection: NWConnection, key: String, initialBuffer: Data) {
    let magic = key + "258EAFA5-E914-47DA-95CA-C5AB0DC85B11"
    let digest = Insecure.SHA1.hash(data: Data(magic.utf8))
    let accept = Data(digest).base64EncodedString()
    let handshake =
      "HTTP/1.1 101 Switching Protocols\r\nUpgrade: websocket\r\nConnection: Upgrade\r\nSec-WebSocket-Accept: \(accept)\r\n\r\n"
    let session = WebSocketSession(script: nextScript())
    connection.send(
      content: Data(handshake.utf8),
      completion: .contentProcessed { [weak self] error in
        guard let self, error == nil else {
          connection.cancel()
          return
        }
        processWebSocketBuffer(initialBuffer, on: connection, session: session)
      }
    )
  }

  private func processWebSocketBuffer(_ buffer: Data, on connection: NWConnection, session: WebSocketSession) {
    var buf = buffer
    while let frame = Self.parseClientFrame(from: &buf) {
      if !handleFrame(frame, on: connection, session: session) {
        return
      }
    }
    let remaining = buf
    connection.receive(minimumIncompleteLength: 1, maximumLength: 65_536) { [weak self] data, _, isComplete, error in
      guard let self, error == nil else {
        connection.cancel()
        return
      }
      var next = remaining
      if let data { next.append(data) }
      if isComplete, next.isEmpty {
        connection.cancel()
      } else {
        processWebSocketBuffer(next, on: connection, session: session)
      }
    }
  }

  private func handleFrame(_ frame: ClientFrame, on connection: NWConnection, session: WebSocketSession) -> Bool {
    switch frame.opcode {
    case 0x1:
      return handleTextFrame(frame.payload, on: connection, session: session)

    case 0x2:
      if !session.began {
        session.began = true
        sendTextFrame(#"{"type":"session.begin"}"#, on: connection)
        sendTextFrame(Self.turnJSON(transcript: session.script.preview), on: connection)
      }
      return true

    case 0x8:
      connection.cancel()
      return false

    case 0x9:
      sendFrame(opcode: 0xA, payload: frame.payload, on: connection)
      return true

    default:
      return true
    }
  }

  private func handleTextFrame(_ payload: Data, on connection: NWConnection, session: WebSocketSession) -> Bool {
    let text = String(data: payload, encoding: .utf8) ?? ""
    guard text.contains("session.terminate"), !session.terminated else {
      return true
    }
    session.terminated = true
    if let closeCode = session.script.closeWebSocketCode {
      sendCloseFrame(code: closeCode, on: connection)
      return false
    }
    let deliver: @Sendable () -> Void = { [weak self] in
      guard let self else {
        return
      }
      sendTextFrame(Self.resultJSON(text: session.script.text), on: connection)
    }
    if session.script.delaySeconds > 0 {
      queue.asyncAfter(deadline: .now() + session.script.delaySeconds, execute: deliver)
    } else {
      deliver()
    }
    return true
  }

  private func sendTextFrame(_ text: String, on connection: NWConnection) {
    sendFrame(opcode: 0x1, payload: Data(text.utf8), on: connection)
  }

  private func sendCloseFrame(code: UInt16, on connection: NWConnection) {
    var payload = Data(count: 2)
    payload[0] = UInt8((code >> 8) & 0xFF)
    payload[1] = UInt8(code & 0xFF)
    let frame = Self.encodeServerFrame(opcode: 0x8, payload: payload)
    connection.send(content: frame, completion: .contentProcessed { _ in connection.cancel() })
  }

  private func sendFrame(opcode: UInt8, payload: Data, on connection: NWConnection) {
    let frame = Self.encodeServerFrame(opcode: opcode, payload: payload)
    connection.send(content: frame, completion: .idempotent)
  }
}
