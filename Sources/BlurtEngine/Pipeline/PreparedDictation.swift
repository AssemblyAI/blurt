// periphery:ignore - public for the standalone iOS keyboard, outside the Mac scan.
/// Keep shortcut replacements local. Only the spoken words can prime a later request.
public struct PreparedDictation: Sendable {
  public let spoken: String
  /// Expanded text without surrounding whitespace for history and keyboard insertion.
  public let text: String
  /// Preserve the original outer whitespace for the session injector's spacing rules.
  let expanded: String

  public init?(_ transcript: String, shortcuts: [TextShortcut]) {
    expanded = TextShortcutExpander.expand(transcript, using: shortcuts)
    guard let original = transcript.trimmedNonEmpty(), let trimmed = expanded.trimmedNonEmpty() else {
      return nil
    }
    spoken = original
    text = trimmed
  }
}
