public import Foundation

#if canImport(FoundationNetworking)
  public import FoundationNetworking
#endif

/// AssemblyAI's LLM Gateway: one `POST /v1/chat/completions`, the
/// OpenAI-shaped chat completion, answered whole.
///
/// What it deliberately doesn't hold: which model, which prompt, or what the
/// reply is for. Those are the calling app's, and arrive as the
/// `GatewayChatRequest` it builds.
public struct GatewayChatClient: Sendable {
  static let endpoint = URL(literal: "https://llm-gateway.assemblyai.com/v1/chat/completions")

  private let transport: any HTTPTransport
  private let userAgent: String?

  /// `userAgent` names the calling app; nil sends URLSession's default.
  public init(transport: any HTTPTransport = URLSession.shared, userAgent: String? = nil) {
    self.transport = transport
    self.userAgent = userAgent
  }

  /// The first choice's text, trimmed, and whether it hit the token cap. Throws
  /// `GatewayChatError.malformed` for a body that isn't a chat completion (a
  /// proxy's page), and `.empty` for one with no text at all — never a bare
  /// `DecodingError` a caller switching on `GatewayChatError` would miss.
  static func reply(from data: Data) throws -> GatewayChatReply {
    guard let completion = try? JSONDecoder().decode(GatewayChatCompletion.self, from: data) else {
      throw GatewayChatError.malformed
    }
    guard let choice = completion.choices.first, let text = choice.message.content?.trimmedNonEmpty() else {
      throw GatewayChatError.empty
    }
    return GatewayChatReply(text: text, truncated: choice.finishReason == "length")
  }

  /// One chat completion: the request, the status and the reply. `timeout` is
  /// the request's idle timeout.
  public func complete(
    _ request: GatewayChatRequest,
    apiKey: String,
    timeout: TimeInterval
  ) async throws -> GatewayChatReply {
    let urlRequest = try URLRequest.jsonPost(
      to: Self.endpoint,
      apiKey: apiKey,
      userAgent: userAgent,
      timeout: timeout,
      body: request
    )
    let (status, data) = try await transport.send(urlRequest)
    guard (200..<300).contains(status) else {
      throw GatewayChatError.status(status)
    }
    return try Self.reply(from: data)
  }
}
