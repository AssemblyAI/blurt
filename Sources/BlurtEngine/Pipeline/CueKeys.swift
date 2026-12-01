/// Which trigger key's voice each cue plays in. The key pressed last is the
/// voice a recording or a read starts in, and its stop cue plays in the voice
/// its start did, whatever key is pressed meanwhile. Pure bookkeeping, so the
/// host's player (the Mac app's `CueSoundPlayer`) only plays what this names.
public struct CueKeys: Sendable {
  /// The key whose press came last: the voice the next recording or read
  /// starts in.
  public private(set) var pressed: TriggerKey
  /// The key a recording's start cue played for.
  private var recording: TriggerKey?
  /// The key a read's start cue played for.
  private var speaking: TriggerKey?

  /// Before any press, `bound`'s voice: the key that dictates.
  public init(bound: TriggerKey) {
    pressed = bound
  }

  /// The keys whose voices `reloads` names: the keys that record (cued on
  /// capture edges) for its dictation half, and the keys that speak (cued
  /// around a read) for its read-aloud half. An ask key does both.
  public static func keys(reloading reloads: CueReprimeSchedule.Reloads, bindings: TriggerKeyBindings) -> [TriggerKey] {
    TriggerKey.allCases.filter { key in
      let action = bindings.action(for: key)
      return (reloads.dictation && action.records) || (reloads.readAloud && action.speaks)
    }
  }

  /// A trigger key's press started something; its voice is the next heard.
  public mutating func keyPressed(_ key: TriggerKey) {
    pressed = key
  }

  /// The key whose voice chimes on recording edge `edge`.
  public mutating func key(for edge: RecordingEdge) -> TriggerKey {
    switch edge {
    case .began:
      recording = pressed
      return pressed

    case .ended:
      defer { recording = nil }
      return recording ?? pressed
    }
  }

  /// The key whose voice plays a read's start cue.
  public mutating func speechStarted() -> TriggerKey {
    speaking = pressed
    return pressed
  }

  /// The key whose voice plays a read's stop cue: the one its start played in.
  public mutating func speechEnded() -> TriggerKey {
    defer { speaking = nil }
    return speaking ?? pressed
  }
}
