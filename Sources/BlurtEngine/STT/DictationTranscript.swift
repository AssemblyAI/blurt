/// One dictation's transcript as the transcriber hands it back, with the two
/// things its request carried that the developer-mode log records: the
/// contextual prompt and the rewrite it asked for.
///
/// Reported by the transcriber rather than rebuilt after the paste. A rebuild
/// re-read the settings once the dictation had ended and re-rendered the prompt
/// from the press's resolved context — while the request may have gone out with
/// only the press-known half (`PressContext.pressKnown`) because the read
/// missed its budget — so the log could record a prompt and a mode that never
/// went on the wire.
public struct DictationTranscript: Sendable, Equatable {
  /// The words to paste: the rewrite or the verbatim transcript, whichever the
  /// transcriber chose.
  public let text: String
  /// The contextual prompt the request carried, exactly as sent — trimming and
  /// the provider's own fit included (on AssemblyAI, `config.stt_prompt`).
  /// Empty when it sent none.
  public let contextPrompt: String
  /// The rewrite the dictation asked for: the `rewrite` handed to
  /// `TranscriberProtocol.transcribe`, which the press resolved once
  /// (`PressStyle.rewrite`). Nil while enhanced transcripts are off and the
  /// verbatim transcript is pasted.
  public let rewrite: RewriteMode?

  public init(text: String, contextPrompt: String = "", rewrite: RewriteMode? = nil) {
    self.text = text
    self.contextPrompt = contextPrompt
    self.rewrite = rewrite
  }
}
