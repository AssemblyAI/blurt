import Foundation

/// The style one dictation is made with, resolved once at press from the
/// trigger key that started it (`TriggerKeyBindings`) — else the main
/// window's selection. A value carried by that dictation (the press command
/// names the key, the session resolves it), so a key's style never moves the
/// main window's sticky selection, and a later press can't restyle a dictation
/// already under way.
///
/// It also carries the press's one reading of the rewrite settings
/// (`rewrite`), for the same reason: the request, the paste and the
/// developer-mode log all act on this value, so a settings change mid-dictation
/// can't split them.
public struct PressStyle: Sendable, Equatable {
  /// Base styling, unnamed, and no rewrite asked for: what a press starts from
  /// before it resolves its own (`DictationSession.performPress`).
  public static let base = Self(instructions: nil, name: nil, rewrite: nil)

  /// Appended to the cleanup instruction — `TranscriptionContext`'s
  /// `styleInstructions`. Nil under base styling or for a blank style.
  public let instructions: String?
  /// The custom style named on the dictation's Recent row. Nil with enhanced
  /// transcripts off (no rewrite, so no style applied) or under base styling.
  public let name: String?
  /// The rewrite this dictation asks for: the chosen model (`RewriteModeStore`)
  /// while enhanced transcripts are on (`SettingSwitch.Kind.enhancedTranscripts`), nil while
  /// the verbatim transcript is pasted. Handed to
  /// `TranscriberProtocol.transcribe`, which reports it back for the log
  /// (`DictationTranscript.rewrite`) — the settings are read here and nowhere
  /// else in a dictation.
  public let rewrite: RewriteMode?
  /// The script the rewrite is asked to write in (`OutputScriptStore`), read with
  /// `rewrite` and for the same reason. Native whenever `rewrite` is nil: the
  /// rewrite isn't pasted, so there is nothing for it to change.
  public let script: OutputScript

  public init(instructions: String?, name: String?, rewrite: RewriteMode?, script: OutputScript = .native) {
    self.instructions = instructions
    self.name = name
    self.rewrite = rewrite
    self.script = script
  }

  /// The style `source` names, or the main window's selection when it names
  /// none — a key with no style, or a style since deleted
  /// (`StyleProfileStore.profile(for:)`).
  init(source: Source, defaults: UserDefaults = .standard) {
    var styleID: String?
    switch source {
    case .mainWindow:
      break

    case .key(let key):
      if case .dictate(let style) = TriggerKeyBindings(defaults: defaults).choice(for: key) {
        styleID = style
      }

    case .style(let id):
      styleID = id
    }
    let profile = StyleProfileStore(defaults: defaults).profile(for: styleID)
    // Read once: the name, the request and the log all follow this one reading.
    let requested =
      SettingSwitch(.enhancedTranscripts, defaults: defaults).isEnabled
      ? RewriteModeStore(defaults: defaults).mode : nil
    self.init(profile: profile, rewrite: requested, script: OutputScriptStore(defaults: defaults).script)
  }

  /// Apply the same rules to a live selection and the keyboard's snapshot.
  /// Verbatim output has no applied style and always uses the native script.
  public init(profile: StyleProfile?, rewrite: RewriteMode?, script: OutputScript) {
    self.init(
      instructions: profile?.appendedInstructions,
      name: rewrite == nil ? nil : profile?.name,
      rewrite: rewrite,
      script: rewrite == nil ? .native : script
    )
  }
}

extension PressStyle {
  /// What a press names its style by: the trigger key that pressed, a style
  /// asked for from outside Blurt (`DictationLink`), or neither — the main
  /// window's selection.
  public enum Source: Sendable, Equatable {
    case mainWindow
    case key(TriggerKey)
    /// A style id (`StyleProfile.id`, or `StyleProfileStore.defaultStyleID`).
    case style(id: String)
  }
}
