/// The user turn of a spoken request about highlighted text: read-aloud's
/// answer (`ReadAloudLLM`) and the rewrite key's rewrite (`SelectionRewriter`).
enum SelectionRequestPrompt {
  /// The selection, then what was said, each in its own tag so the model
  /// can't mistake one for the other.
  static func text(_ request: String, about selection: String) -> String {
    "<highlighted_text>\n\(selection)\n</highlighted_text>\n\n<spoken_request>\n\(request)\n</spoken_request>"
  }
}
