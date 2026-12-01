#if os(macOS)
  import CoreGraphics

  /// The keystrokes Blurt synthesizes: the paste's ⌘V (`KeyInjector.postCmdV`),
  /// the read-aloud press's ⌘C (`postCmdC`, for `SelectionCopy`) and a voice
  /// command's shortcut (`SystemVoiceCommandPerformer`). Built here and posted
  /// here — to the annotated session tap, never the HID tap (`post`) — so every
  /// synthesized chord lands the same way.
  enum SyntheticInput {
    /// The US-ANSI position of C (`kVK_ANSI_C`): only the fallback for when the
    /// user's layout can't be read. Spelled as a literal because the Carbon
    /// constant isn't importable in the tests that pin it.
    static let ansiC: CGKeyCode = 0x08

    /// A key-down/key-up pair for `virtualKey` with `flags` on both — the
    /// paste's ⌘V, the copy's ⌘C, a voice command's shortcut.
    static func keyEvents(virtualKey: CGKeyCode, flags: CGEventFlags) -> (down: CGEvent, up: CGEvent)? {
      guard let source = CGEventSource(stateID: .combinedSessionState),
        let down = CGEvent(keyboardEventSource: source, virtualKey: virtualKey, keyDown: true),
        let up = CGEvent(keyboardEventSource: source, virtualKey: virtualKey, keyDown: false)
      else {
        return nil
      }
      // Set on both: a key-up carrying no ⌘ reads as the modifier having been
      // released mid-chord, which some apps treat as cancelling the shortcut.
      down.flags = flags
      up.flags = flags
      return (down, up)
    }

    /// The Cmd-C pair, for the read-aloud press's copy fallback (`SelectionCopy`).
    static func cmdCEvents(virtualKey: CGKeyCode = ansiC) -> (down: CGEvent, up: CGEvent)? {
      keyEvents(virtualKey: virtualKey, flags: .maskCommand)
    }

    /// Posts Cmd-C, the same way and for the same reasons as
    /// `KeyInjector.postCmdV`. The annotated session tap also sits *after* the
    /// trigger's own session tap, so `DictationKeyTap` never sees this
    /// keystroke. Otherwise its `keyDown` would read as a ⌘-combo and cancel the
    /// very press that asked for the copy. The key is resolved on the user's
    /// layout for the same reason: on Turkish-F the US C key types "v", and a ⌘C
    /// there pasted instead.
    static func postCmdC() async -> Bool {
      let key = await KeyboardLayout.commandKeyCode(for: "c", ansiFallback: ansiC)
      return post(cmdCEvents(virtualKey: key))
    }

    /// Posts `events` — down, then up — or answers `false` when they couldn't
    /// be built.
    static func post(_ events: (down: CGEvent, up: CGEvent)?) -> Bool {
      guard let (down, up) = events else {
        return false
      }
      // Post to the annotated session tap rather than the HID tap: the session tap
      // honors exactly the flags set above instead of OR-ing in the live hardware
      // modifier state, so a still-held hotkey modifier can't corrupt Cmd-V into a
      // combo the target app ignores. (We deliberately don't suppress local events
      // during the post: `setLocalEventsFilterDuringSuppressionState` lingers for
      // the source's ~0.25s suppression interval and would swallow the user's next
      // dictation keypress right after a paste — the annotated tap already prevents
      // the modifier merge that suppression was guarding against.)
      down.post(tap: .cgAnnotatedSessionEventTap)
      up.post(tap: .cgAnnotatedSessionEventTap)
      return true
    }
  }
#endif
