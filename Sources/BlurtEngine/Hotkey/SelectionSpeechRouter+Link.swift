#if os(macOS)
  extension SelectionSpeechRouter {
    /// A dictation link opened (`DictationLink`): start a dictation in the
    /// style `id` names, or end the one recording
    /// (`SelectionSpeechRouting.toggleDictation(style:)`).
    public func toggleDictation(style id: String?) {
      perform(routing.toggleDictation(style: id))
    }
  }
#endif
