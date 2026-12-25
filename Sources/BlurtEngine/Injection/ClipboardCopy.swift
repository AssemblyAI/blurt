#if os(macOS)
  /// A plain copy the shell makes on the user's behalf — the history's Copy
  /// actions — written through `SystemClipboard` like every other Blurt write,
  /// so it is counted as Blurt's own. Read-aloud's selection copy then can't take
  /// it for the selected text, and its late-copy watcher never restores over it.
  public enum ClipboardCopy: Sendable {
    /// Puts `text` on the general pasteboard as an ordinary, non-transient item:
    /// the user asked for it, so a clipboard manager keeping it is the point.
    public static func copy(_ text: String) {
      SystemClipboard().write(text, concealed: false)
    }
  }
#endif
