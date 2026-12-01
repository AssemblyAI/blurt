public import Foundation

/// One of the engine's on/off settings, read from `UserDefaults`: which switch
/// (`kind`, carrying its key and its unset value) over which defaults.
///
/// **Read-only, all of them.** Each switch's Settings toggle binds `@AppStorage` to
/// `Kind.defaultsKey` and is the slot's sole writer, so a setter here would have no
/// production caller — only tests, which is the hazard `KeysSettingsTab` documents
/// in the other direction. Rather than leave a write path nothing exercised, there
/// is none; seed the slot to change a switch.
///
/// `isEnabled` reads through to `defaults` on every access rather than snapshotting
/// at init, so a Settings change lands on the next read without a rebuild — the
/// next dictation, the next Escape, the next log write.
///
/// The five switches were five copies of one store (`DeveloperModeStore`,
/// `EnhancedTranscriptsStore`, …) until 2026-12; each one's reasons now live on its
/// `Kind` case.
///
/// Not `Sendable`: it holds a `UserDefaults`, which the SDK doesn't mark so, and
/// every reader builds one where it reads it.
public struct SettingSwitch {
  /// Which switch, with the key it persists under and what an unset slot reads as.
  public enum Kind: CaseIterable, Sendable {
    /// Developer mode. Off by default; the Settings window's Advanced pane flips
    /// it. While on, each completed dictation is appended to `DictationLog` — that
    /// gate is the switch's only effect, so a user who never opts in has no
    /// dictation text on disk.
    case developerMode

    /// Enhanced transcripts. **On** by default; the Settings window's
    /// Transcription section flips it.
    ///
    /// **A response-side switch, not a request-side one.** Every dictation
    /// request carries `llm_instruction` regardless, so the response always holds
    /// both the verbatim transcript and the cleanup rewrite (disfluencies removed,
    /// punctuation fixed); this flag decides which one gets pasted — see
    /// `AssemblyAITranscriber.transcript(from:enhanced:)`, which also records what
    /// that costs a user who has it off. Read once at each press
    /// (`PressStyle.rewrite`), so a change applies to the very next dictation.
    ///
    /// Unset means on because the cleanup rewrite is the product's default
    /// behavior, so only an explicit opt-out disables it.
    case enhancedTranscripts

    /// The experimental "Escape cancels a dictation" switch. Off by default; the
    /// Settings window's Advanced pane flips it (its Experimental section), so the
    /// gesture can be trialled before it is everyone's. Developer mode has no say
    /// in it. `DictationKeyTap` reads it at each Escape, so a change applies to the
    /// next keystroke.
    case escapeCancel

    /// The experimental "pause music while dictating" switch. Off by default; the
    /// Settings window's Advanced pane flips it (its Experimental section), so the
    /// pause can be trialled before it is everyone's. Developer mode has no say in
    /// it. Music bleeding into the microphone is the transcript's problem, not just
    /// the listener's.
    ///
    /// Scoped to the players that can be paused *precisely*: `MediaPlayerApp`
    /// entries expose `player state`, so a dictation acts only on one that is
    /// already playing and resumes only what it paused. Nothing can start unbidden.
    ///
    /// **Browsers are deliberately not covered** — see `MediaPlayerApp` for the
    /// three detection routes that were measured and rejected, and for the blind
    /// media-key fallback that was built, tested in real use, and removed. Don't add
    /// a switch for it back.
    ///
    /// The host reads this at the start of each dictation, so a change applies to
    /// the very next one.
    case mediaPause

    /// The main window's "Auto-record meetings" switch: when on, a recording
    /// starts as a meeting does and stops after it ends (`MeetingAutoRecord`).
    ///
    /// **Off unless switched on** — it records the user's microphone and Mac audio
    /// without a press, so it is never a default.
    case meetingAutoRecord

    /// UserDefaults key holding the switch. Public so SwiftUI views can observe it
    /// directly (`@AppStorage`) and re-render on change.
    public var defaultsKey: String { key.key }

    /// The value an unset key reads as. Public so a Settings toggle's `@AppStorage`
    /// default comes from here instead of restating it — the view and the engine
    /// have to agree about the empty slot, and when both spelled it out the view's
    /// answer drove the UI while the store's drove the request.
    public var defaultValue: Bool {
      switch self {
      case .enhancedTranscripts:
        true

      case .developerMode, .escapeCancel, .mediaPause, .meetingAutoRecord:
        false
      }
    }

    /// The `DefaultsKey` case this switch persists under.
    var key: DefaultsKey {
      switch self {
      case .developerMode:
        .developerMode

      case .enhancedTranscripts:
        .enhancedTranscripts

      case .escapeCancel:
        .escapeCancelsDictation

      case .mediaPause:
        .pauseMedia

      case .meetingAutoRecord:
        .autoRecordMeetings
      }
    }
  }

  /// Which switch this reads.
  let kind: Kind

  private let defaults: UserDefaults

  /// The switch as `defaults` holds it, or `kind.defaultValue` while the slot is
  /// unset. A presence check rather than `bool(forKey:)`, which reads a missing key
  /// as false — right for the off-by-default switches, wrong for enhanced
  /// transcripts.
  public var isEnabled: Bool {
    defaults.object(forKey: kind.defaultsKey) as? Bool ?? kind.defaultValue
  }

  /// The `kind` switch over `defaults`; tests pass an isolated suite.
  public init(_ kind: Kind, defaults: UserDefaults = .standard) {
    self.kind = kind
    self.defaults = defaults
  }
}
