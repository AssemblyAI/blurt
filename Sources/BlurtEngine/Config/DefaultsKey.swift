// No `import Foundation`: this is a bare `String`-raw-value enum, so nothing here
// needs it, and `swiftlint analyze`'s unused_import rule fails the build on one.
// The stores that actually touch `UserDefaults` import it themselves.

/// Every `UserDefaults` key an engine settings store persists, defined once.
///
/// The stores don't spell their key as a string literal — each one's `defaultsKey`
/// reads a case from here — so the roster `PersistedSettings.resetAll` sweeps is
/// `allCases` rather than a hand-maintained list. That's the point: adding a store
/// means adding a case, and a case is in the sweep the moment it exists. The list
/// and the sweep can no longer disagree, which is what a copied-and-edited store
/// used to get wrong (the overlay origin and a since-removed update-check stamp
/// were both missed once, and a UI-test run inherited them).
///
/// A key that is *not* a user setting stays out of this enum on purpose — see
/// `SigningIdentityMigration.lastSigningIdentityDefaultsKey`, which records what the
/// TCC migration already did. Those also don't carry the host prefix every case
/// here does, and `DefaultsKeyTests` pins that so the distinction stays visible.
///
/// Raw values are the **unprefixed** half of the on-disk contract: the key actually
/// written is `key`, the host identity's `defaultsPrefix` followed by the raw value,
/// so Blurt still writes `BlurtSoundPack` and a host that configures its own prefix
/// gets its own namespace instead of writing into Blurt's. **Renaming a raw value
/// silently abandons every existing user's setting**, so change a case name freely
/// and its raw value never — and see `HostIdentity.defaultsPrefix` for why the
/// prefix carries the same warning.
enum DefaultsKey: String, CaseIterable {
  case triggerKeyCode = "TriggerKeyCode"
  case triggerActivation = "TriggerActivation"
  /// What each trigger key does — dictate with a style, read aloud, ask, or
  /// nothing (`TriggerKeyStyleStore`). The raw value predates read and ask.
  case triggerKeyStyles = "TriggerKeyStyles"
  /// Each trigger key's own start/stop cue voice (`TriggerKeySoundStore`).
  case triggerKeySounds = "TriggerKeySounds"
  /// Whether a right ⌃ press has ever been seen (`RightControlAvailability`).
  case rightControlSeen = "RightControlSeen"
  case soundPack = "SoundPack"
  /// Read-aloud's start/stop cue voice (`SoundPackStore`, `.readAloud`).
  case readAloudSoundPack = "ReadAloudSoundPack"
  /// Control Your Mac's start/stop cue voice (`SoundPackStore`, `.command`).
  case commandSoundPack = "CommandSoundPack"
  case keyTerms = "KeyTerms"
  case developerMode = "DeveloperMode"
  case enhancedTranscripts = "EnhancedTranscripts"
  /// Which model the cleanup rewrite runs on (`RewriteModeStore`).
  case rewriteMode = "RewriteMode"
  /// Which script the cleanup rewrite writes in (`OutputScriptStore`).
  case outputScript = "OutputScript"
  /// The pre-profiles single custom-style field. `StyleProfileStore` still
  /// *reads* it — an install that predates profiles has its text here and no
  /// list — so the case stays, and its raw value with it.
  case customStyle = "CustomStyle"
  /// `StyleProfileStore` persists the list and the active id separately, so it
  /// owns three keys: these two and the legacy field above.
  case styleProfiles = "StyleProfiles"
  case activeStyleProfile = "ActiveStyleProfile"
  /// `OverlayOriginStore` persists a point, so it owns two keys rather than one.
  case overlayCustomOriginX = "OverlayCustomOriginX"
  case overlayCustomOriginY = "OverlayCustomOriginY"
  /// The CoreAudio UID of the input device dictation is pinned to, or empty for
  /// "same as system" (`MicDeviceStore`).
  case micDeviceUID = "MicDeviceUID"
  /// The JSON list of spoken-phrase → text expansions (`TextShortcutStore`).
  case textShortcuts = "TextShortcuts"
  /// Read-aloud's playback speed, whether it rewrites the text for listening
  /// first, and its voice (`ReadAloudStyleStore`, which owns all three).
  case readAloudSpeed = "ReadAloudSpeed"
  case readAloudSkipsJargon = "ReadAloudSkipsJargon"
  case readAloudVoice = "ReadAloudVoice"
  /// Whether a recording starts and stops on its own with meetings
  /// (`SettingSwitch.Kind.meetingAutoRecord`).
  case autoRecordMeetings = "AutoRecordMeetings"
  /// Whether a recording pauses Spotify and Apple Music
  /// (`SettingSwitch.Kind.mediaPause`).
  case pauseMedia = "PauseMediaWhileDictating"

  /// The key this case actually reads and writes, under the configured host
  /// identity. A computed property rather than a stored string because the
  /// identity is only known once the host has configured it — and because it is
  /// then fixed for the process, so this resolves to the same value every time.
  var key: String { key(in: .current) }

  /// The key this case would write under `identity`. Split out so the tests can
  /// pin the composition against a value instead of the process-wide identity,
  /// which every other suite is reading concurrently.
  func key(in identity: HostIdentity) -> String { identity.defaultsKey(rawValue) }
}
