import Foundation
import Testing

@testable import BlurtEngine

/// Every on/off switch, through the one type that reads them all.
///
/// Each switch is read-only, so what it has to agree with is the slot its Settings
/// toggle writes through `@AppStorage` — which is what these seed, rather than a
/// setter no production code calls.
@Suite("SettingSwitch")
struct SettingSwitchTests {
  /// The unprefixed on-disk name of each switch's slot. Renaming one silently
  /// abandons every existing user's setting, so they are pinned here as literals.
  private static let rawKeys: [SettingSwitch.Kind: String] = [
    .developerMode: "DeveloperMode",
    .enhancedTranscripts: "EnhancedTranscripts",
    .escapeCancel: "EscapeCancelsDictation",
    .mediaPause: "PauseMediaWhileDictating",
    .meetingAutoRecord: "AutoRecordMeetings",
  ]

  @Test("persists under its own key", arguments: SettingSwitch.Kind.allCases)
  func key(kind: SettingSwitch.Kind) {
    #expect(kind.key.rawValue == Self.rawKeys[kind])
    #expect(kind.defaultsKey == kind.key.key)
  }

  @Test("only enhanced transcripts is on by default")
  func defaultValues() {
    // The cleanup rewrite is the product's default behavior; every other switch
    // (developer mode's log, the experimental gestures, recording a meeting
    // without a press) is something the user opts into.
    let onByDefault = SettingSwitch.Kind.allCases.filter(\.defaultValue)
    #expect(onByDefault == [.enhancedTranscripts])
  }

  @Test("an unset slot reads as the switch's default", arguments: SettingSwitch.Kind.allCases)
  func unsetReadsDefault(kind: SettingSwitch.Kind) {
    #expect(SettingSwitch(kind, defaults: freshDefaults()).isEnabled == kind.defaultValue)
  }

  @Test("reads back the switch the Settings toggle writes", arguments: SettingSwitch.Kind.allCases)
  func readsBackTheToggledSlot(kind: SettingSwitch.Kind) {
    let defaults = freshDefaults()
    let setting = SettingSwitch(kind, defaults: defaults)
    defaults.set(true, forKey: kind.defaultsKey)
    #expect(setting.isEnabled)
    // Same instance: the switch reads through to `defaults` on every access rather
    // than snapshotting at init, so a Settings change lands on the next read.
    defaults.set(false, forKey: kind.defaultsKey)
    #expect(!setting.isEnabled)
  }

  /// Developer mode has no say in the experimental switches, nor they in it: each
  /// reads its own slot and nothing else.
  @Test("the other switches don't turn it on, or off", arguments: SettingSwitch.Kind.allCases)
  func independentOfTheOthers(kind: SettingSwitch.Kind) {
    let defaults = freshDefaults()
    let setting = SettingSwitch(kind, defaults: defaults)
    for other in SettingSwitch.Kind.allCases where other != kind {
      defaults.set(!kind.defaultValue, forKey: other.defaultsKey)
    }
    #expect(setting.isEnabled == kind.defaultValue)
  }
}
