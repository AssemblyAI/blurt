import Foundation
import Testing

@testable import BlurtEngine

@Suite("ChatReply.whole")
struct GatewayReplyTests {
  @Test("a finished reply is its text")
  func finished() throws {
    #expect(try ChatReply(text: "Hey Dan", truncated: false).whole() == "Hey Dan")
  }

  @Test("a reply cut off at the token cap is refused, whatever text it has")
  func truncated() {
    #expect(throws: GatewayReplyError.truncated) { try ChatReply(text: "Hey", truncated: true).whole() }
  }

  @Test("a reply with no text, or only whitespace, is refused as empty")
  func empty() {
    #expect(throws: GatewayReplyError.empty) { try ChatReply(text: "", truncated: false).whole() }
    #expect(throws: GatewayReplyError.empty) { try ChatReply(text: " \n ", truncated: false).whole() }
  }

  @Test("the messages name the reply, not any one client's job")
  func messages() {
    #expect(GatewayReplyError.truncated.localizedDescription == "The response was incomplete. Try a shorter request.")
    #expect(GatewayReplyError.empty.localizedDescription == "The service returned an empty response. Try again.")
  }

  @Test("every request is at temperature 0, the system prompt first")
  func deterministic() {
    let request = ChatRequest.deterministic(system: "Be brief.", user: "Hi", maxTokens: 8, tier: .capable)
    #expect(request.temperature == 0)
    #expect(request.tier == .capable)
    #expect(request.maxTokens == 8)
    #expect(request.messages.map(\.role) == ["system", "user"])
    #expect(request.messages.map(\.content) == ["Be brief.", "Hi"])
  }
}
