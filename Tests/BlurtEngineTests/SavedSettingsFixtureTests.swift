import CoreGraphics
import Foundation
import Testing

@testable import BlurtAssemblyAI
@testable import BlurtEngine

/// Settings exactly as past releases left them (`Tests/SavedData/<release>/defaults.plist`),
/// read through today's stores. Each store's own suite pins its rules against
/// values it wrote itself; only these hold today's reader to what an install
/// that upgraded from an older release actually has on disk — a renamed key, a
/// changed encoding or a dropped spelling reads back as an unset default, which
/// looks to the user like the setting was lost.
@Suite("Saved settings from past releases")
struct SavedSettingsFixtureTests {
  /// Keys a snapshot holds that are not settings: they record what a migration did.
  static let markers: Set<String> = [TriggerKeyStore.staleFunctionMigrationKey]

  /// Keys a past release wrote that nothing reads any more, and why. Removing a
  /// `DefaultsKey` case means adding its key here, which is the moment to decide
  /// whether the setting needs carrying over to whatever replaced it.
  static let retired: [String: String] = [
    "BlurtLastUpdateCheck": "the update-check stamp, gone when Sparkle took the checks over (v0.1.58)",
    "BlurtTriggerKeyActivations": "per-key activations, folded into the one TriggerActivation (v0.1.69)",
    "BlurtEscapeCancelsDictation": "the Escape switch, removed after v0.1.73",
    "autoDictate": "iOS dictation always starts with a tap",
    "SessionTurnedOff": "iOS no longer starts a session on launch",
    "listeningWindowMinutes": "iOS no longer holds the microphone between dictations",
    "airPodsMic": "the app no longer selects a microphone for a session",
    "keyboardEverSeen": "iOS now checks keyboard registration and Full Access directly",
  ]

  // The ids the snapshots use for profiles and shortcuts.
  static let emailID = "8E2A4C6D-1B3F-4A5E-9C7D-0F1E2D3C4B5A"
  static let slackID = "3C1D5E7F-2A4B-4C6D-8E0F-1A2B3C4D5E6F"
  static let notesID = "B7A1C2D3-E4F5-4A6B-9C8D-0E1F2A3B4C5D"
  static let signOffID = "D1E2F3A4-B5C6-4D7E-8F9A-0B1C2D3E4F5A"
  static let onMyWayID = "A9B8C7D6-E5F4-4A3B-8C2D-1E0F9A8B7C6D"

  /// The voices the snapshots name. The app's catalog is the app's; what the
  /// engine owns is that the id saved under each cue's key is the one read back.
  static func catalog() -> SoundPackCatalog {
    let ids = ["rom1a-1", "rom1a-2", "rom1a-3", "rom1a-7", "rom1a-9"]
    return SoundPackCatalog(voices: ids.map { SoundPack(id: $0, label: $0, group: "DX7") }, defaultVoiceID: "rom1a-1")
  }

  static func soundID(_ cue: SoundPackStore.Cue, in defaults: UserDefaults) -> String {
    SoundPackStore(catalog: catalog(), cue: cue, defaults: defaults).soundPack.id
  }

  static func shortcut(_ id: String, _ trigger: String, _ expansion: String) throws -> TextShortcut {
    TextShortcut(id: try #require(UUID(uuidString: id)), trigger: trigger, expansion: expansion)
  }

  @Test("every setting saved today has a sample in some snapshot")
  func everyKeyHasASnapshot() throws {
    var frozen = Set<String>()
    for snapshot in SavedData.snapshots(holding: "defaults.plist") {
      frozen.formUnion(try SavedData.values(snapshot).keys)
    }
    let missing = DefaultsKey.allCases.map(\.key).filter { !frozen.contains($0) }
    #expect(
      missing.isEmpty,
      "no snapshot holds \(missing) — add each, as the store writes it, to Tests/SavedData/next/defaults.plist"
    )
  }

  @Test("every key a snapshot holds is a setting today, a marker, or retired on purpose")
  func noKeyIsDroppedSilently() throws {
    let known = Set(DefaultsKey.allCases.map(\.key)).union(Self.markers).union(Self.retired.keys)
    for snapshot in SavedData.snapshots(holding: "defaults.plist") {
      for key in try SavedData.values(snapshot).keys where !known.contains(key) {
        Issue.record("\(snapshot) saved \(key), which nothing reads — carry it over, or list it in `retired`")
      }
    }
  }

  @Test("v0.1.39: the Blurt-prefixed keys, the pre-profiles style, and fn moved off at launch")
  func v0139() throws {
    let defaults = try SavedData.defaults("v0.1.39")
    let triggerKeys = TriggerKeyStore(defaults: defaults)
    #expect(triggerKeys.triggerKey == .function)
    triggerKeys.migrateStaleFunctionBinding()
    #expect(triggerKeys.triggerKey == .rightCommand)
    #expect(Self.soundID(.dictation, in: defaults) == "rom1a-7")
    #expect(KeyTermsStore(defaults: defaults).terms == ["AssemblyAI", "Blurt", "Kubernetes"])
    #expect(SettingSwitch(.developerMode, defaults: defaults).isEnabled)
    #expect(!SettingSwitch(.enhancedTranscripts, defaults: defaults).isEnabled)
    let styles = StyleProfileStore(defaults: defaults)
    let legacy = StyleProfile(
      id: StyleProfileStore.legacyProfileID,
      name: StyleProfileStore.legacyProfileName,
      instructions: "Always write in lowercase."
    )
    #expect(styles.profiles == [legacy])
    #expect(styles.profile(for: nil) == legacy)
    #expect(OverlayOriginStore(defaults: defaults).origin == CGPoint(x: 812.5, y: 64))
  }

  @Test("v0.1.57: style profiles over the old field, the activation, a pinned mic, text shortcuts")
  func v0157() throws {
    let defaults = try SavedData.defaults("v0.1.57")
    let triggerKeys = TriggerKeyStore(defaults: defaults)
    triggerKeys.migrateStaleFunctionBinding()
    #expect(triggerKeys.triggerKey == .rightOption)
    #expect(TriggerKeyBindings(defaults: defaults).activation == .hold)
    #expect(Self.soundID(.dictation, in: defaults) == SoundPack.silent.id)
    #expect(KeyTermsStore(defaults: defaults).terms == ["Blurt", "Swift"])
    #expect(!SettingSwitch(.developerMode, defaults: defaults).isEnabled)
    #expect(SettingSwitch(.enhancedTranscripts, defaults: defaults).isEnabled)
    let styles = StyleProfileStore(defaults: defaults)
    #expect(styles.profiles.map(\.id.uuidString) == [Self.emailID, Self.slackID])
    #expect(styles.profiles.map(\.name) == ["Email", "Slack"])
    #expect(styles.profile(for: nil)?.instructions == "Casual, no sign-off.")
    #expect(MicDeviceStore(defaults: defaults).selection == .pinned(uid: "BuiltInMicrophoneDevice"))
    let signOff = try Self.shortcut(Self.signOffID, "sign off", "Best,\nSam")
    #expect(TextShortcutStore(defaults: defaults).shortcuts == [signOff])
    #expect(OverlayOriginStore(defaults: defaults).origin == nil)
  }

  @Test("v0.1.65: per-key actions, the read-aloud settings, the rewrite mode")
  func v0165() throws {
    let defaults = try SavedData.defaults("v0.1.65")
    let bindings = TriggerKeyBindings(defaults: defaults)
    #expect(bindings.bound == .rightCommand)
    #expect(bindings.activation == .tap)
    #expect(bindings.choice(for: .rightCommand) == .dictate(style: Self.emailID))
    #expect(bindings.choice(for: .leftOption) == .readAloud)
    #expect(bindings.choice(for: .rightOption) == .ask)
    let styles = StyleProfileStore(defaults: defaults)
    #expect(bindings.choice(for: .rightCommand, profiles: styles.profiles) == .dictate(style: Self.emailID))
    #expect(styles.profile(for: nil) == nil)
    #expect(Self.soundID(.dictation, in: defaults) == "rom1a-3")
    #expect(Self.soundID(.readAloud, in: defaults) == SoundPack.silent.id)
    #expect(RewriteModeStore(defaults: defaults).mode == .fast)
    #expect(MicDeviceStore(defaults: defaults).selection == .systemDefault)
    let readAloud = ReadAloudStyleStore(defaults: defaults).style
    #expect(readAloud == ReadAloudStyle(rate: 1.5, skipsJargon: false, voiceID: "aai-buford"))
    // Buford has left the catalog (it lists the docs' voices only): the saved
    // id stays as written and speaks with the default.
    #expect(ReadAloudVoice.assemblyAIVoice(id: readAloud.voiceID).id == "aai-kyla")
  }

  @Test("v0.1.73: every setting the latest release saved")
  func v0173() throws {
    let defaults = try SavedData.defaults("v0.1.73")
    let bindings = TriggerKeyBindings(defaults: defaults)
    #expect(bindings.bound == .leftCommand)
    #expect(bindings.activation == .tapOrHold)
    let choices = [TriggerKey.leftCommand, .leftOption, .leftControl, .rightOption, .rightCommand, .function]
      .map(bindings.choice(for:))
    #expect(choices == [.dictate, .readAloud, .command, .ask, .rewrite, .compose])
    #expect(TriggerKeySoundStore(defaults: defaults).soundID(for: .leftOption) == "rom1a-9")
    let cues = [SoundPackStore.Cue.dictation, .readAloud, .command].map { Self.soundID($0, in: defaults) }
    #expect(cues == ["rom1a-1", "rom1a-2", SoundPack.silent.id])
    #expect(KeyTermsStore(defaults: defaults).terms == ["AssemblyAI", "Universal-3"])
    #expect(SettingSwitch(.developerMode, defaults: defaults).isEnabled)
    #expect(SettingSwitch(.enhancedTranscripts, defaults: defaults).isEnabled)
    #expect(RewriteModeStore(defaults: defaults).mode == .smart)
    let styles = StyleProfileStore(defaults: defaults)
    #expect(styles.profiles.map(\.id.uuidString) == [Self.emailID, Self.notesID])
    #expect(styles.profile(for: nil)?.name == "Notes")
    #expect(OverlayOriginStore(defaults: defaults).origin == CGPoint(x: 400, y: 900.25))
    let mic = MicDeviceStore(defaults: defaults).selection
    #expect(mic == .pinned(uid: "AppleUSBAudioEngine:Generic:USB Mic:1100000:1"))
    let shortcuts = try [
      Self.shortcut(Self.signOffID, "sign off", "Best,\nSam"),
      Self.shortcut(Self.onMyWayID, "omw", "On my way!"),
    ]
    #expect(TextShortcutStore(defaults: defaults).shortcuts == shortcuts)
    let readAloud = ReadAloudStyleStore(defaults: defaults).style
    #expect(readAloud == ReadAloudStyle(rate: 2, skipsJargon: true, voiceID: "aai-jane"))
    #expect(SettingSwitch(.meetingAutoRecord, defaults: defaults).isEnabled)
    #expect(SettingSwitch(.mediaPause, defaults: defaults).isEnabled)
  }
}
