extension ChatRequest {
  /// A system prompt and one user turn, at temperature 0.
  static func deterministic(system: String, user: String, maxTokens: Int, tier: ChatModelTier) -> Self {
    deterministic(system: system, turns: [.init(role: "user", content: user)], maxTokens: maxTokens, tier: tier)
  }

  /// A system prompt and the turns after it, at temperature 0: a retry that
  /// shows the model its own unusable reply and what was wrong with it takes
  /// more than one.
  static func deterministic(
    system: String,
    turns: [Message],
    maxTokens: Int,
    tier: ChatModelTier
  ) -> Self {
    Self(
      tier: tier,
      messages: [.init(role: "system", content: system)] + turns,
      maxTokens: maxTokens,
      // The same input should come back the same way twice: a client that
      // asks again, or a test that measures a prompt, sees what the model
      // makes of the input rather than the luck of the draw.
      temperature: 0
    )
  }
}
