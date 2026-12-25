import Foundation
import Testing

@testable import BlurtEngine

/// What each trigger key does and how it's pressed (`TriggerKeyBindings`, over
/// `TriggerKeyStyleStore` and `TriggerActivationStore`), and the style one
/// dictation uses without moving the main window's selection (`PressStyle`
/// over `StyleProfileStore.profile(for:)`).
@Suite("TriggerKeyBindings")
struct TriggerKeyStyleTests {
  /// Raw `CGEventFlags` as macOS reports a lone press of each key: the generic
  /// modifier bit, the key's own device bit, and the non-coalesced bit (0x100).
  private static let pressedFlags: [TriggerKey: UInt64] = [
    .rightCommand: 0x10_0000 | 0x10 | 0x100,
    .rightOption: 0x8_0000 | 0x40 | 0x100,
    .function: 0x80_0000 | 0x100,
    .leftCommand: 0x10_0000 | 0x08 | 0x100,
    .leftOption: 0x8_0000 | 0x20 | 0x100,
    .leftControl: 0x4_0000 | 0x01 | 0x100,
    .rightControl: 0x4_0000 | 0x2000 | 0x100,
  ]

  private let defaults = freshDefaults()
  private let casual = StyleProfile(name: "Casual", instructions: "keep it breezy")
  private let formal = StyleProfile(name: "Formal", instructions: "no contractions")

  private var choices: TriggerKeyStyleStore { TriggerKeyStyleStore(defaults: defaults) }
  private var bindings: TriggerKeyBindings { TriggerKeyBindings(defaults: defaults) }

  /// A style store holding both profiles with Formal selected in the main window.
  private func formalSelected() -> StyleProfileStore {
    let store = StyleProfileStore(defaults: defaults)
    store.profiles = [casual, formal]
    store.activate(formal)
    return store
  }

  @Test("an untouched install: the bound key dictates, left ⌥ reads aloud, the rest are off")
  func untouchedDefaults() {
    #expect(defaults.string(forKey: TriggerKeyStyleStore.defaultsKey) == nil)
    #expect(bindings.enabledKeys == [.rightCommand, .leftOption])
    #expect(bindings.choice(for: .rightCommand) == .dictate)
    #expect(bindings.action(for: .leftOption) == .readAloud)
    // Left ⌘ is off: it's down for every shortcut and ⌘-click.
    #expect(bindings.action(for: .leftCommand) == .off)
    TriggerKeyStore(defaults: defaults).triggerKey = .function
    #expect(bindings.enabledKeys == [.function, .leftOption])
  }

  @Test("any key can read aloud or ask, and Off sticks where the default isn't Off")
  func actions() {
    choices.setChoice(.ask, for: .leftControl)
    choices.setChoice(.readAloud, for: .rightOption)
    choices.setChoice(.off, for: .leftOption)
    #expect(bindings.action(for: .leftControl) == .ask)
    #expect(bindings.action(for: .rightOption) == .readAloud)
    #expect(bindings.action(for: .leftOption) == .off)
    #expect(bindings.enabledKeys == [.rightCommand, .rightOption, .leftControl])
    // Back to their defaults: no entries left behind.
    choices.setChoice(.readAloud, for: .leftOption)
    choices.setChoice(.off, for: .rightOption)
    choices.setChoice(.off, for: .leftControl)
    #expect(defaults.string(forKey: TriggerKeyStyleStore.defaultsKey) == "{}")
  }

  @Test("choices keep the stored form styles had before read and ask")
  func rawForm() {
    for choice in [
      TriggerKeyChoice.off, .readAloud, .ask, .rewrite, .compose, .command, .dictate,
      .dictate(style: UUID().uuidString),
    ] {
      #expect(TriggerKeyChoice(raw: choice.raw) == choice)
    }
    #expect(TriggerKeyChoice(raw: "current") == .dictate)
  }

  @Test("the bound key does what its entry says; with nothing dictating there is no dictation key")
  func boundKeyFollowsItsEntry() {
    let reading = TriggerKeyBindings(
      boundKeyCode: TriggerKey.rightCommand.keyCode, choicesRaw: #"{"54":"read-aloud"}"#, activationRaw: ""
    )
    #expect(reading.choice(for: .rightCommand) == .readAloud)
    #expect(reading.dictationKey == nil)
    #expect(reading.dictatingKeys.isEmpty)
    // It still shows on the main window, as the reading key it now is.
    #expect(reading.extraKeys == [.rightCommand, .leftOption])
    let untouched = TriggerKeyBindings(boundKeyCode: TriggerKey.rightCommand.keyCode, choicesRaw: "", activationRaw: "")
    #expect(untouched.dictationKey == .rightCommand)
  }

  @Test("taking the bound key off dictation moves the binding to the next dictating key")
  func movingTheBinding() {
    choices.setChoice(.dictate(style: casual.id.uuidString), for: .function)
    choices.setChoice(.readAloud, for: .rightCommand)
    #expect(bindings.bound == .function)
    #expect(bindings.action(for: .rightCommand) == .readAloud)
    // The new bound key keeps the style it dictated with.
    #expect(bindings.choice(for: .function) == .dictate(style: casual.id.uuidString))
  }

  @Test("with several keys left dictating, the binding moves to the first of them in key order")
  func movingTheBindingPicksTheFirstDictatingKey() {
    choices.setChoice(.dictate, for: .leftControl)
    choices.setChoice(.dictate, for: .function)
    choices.setChoice(.off, for: .rightCommand)
    #expect(bindings.dictatingKeys == [.function, .leftControl])
    #expect(bindings.bound == .function)
  }

  @Test("the last dictating key can be turned off, and the next key to dictate takes the binding")
  func lastDictatingKeyTurnsOff() {
    choices.setChoice(.off, for: .rightCommand)
    #expect(bindings.dictatingKeys.isEmpty)
    #expect(bindings.dictationKey == nil)
    #expect(bindings.enabledKeys == [.leftOption])
    // A styled dictation is still a dictation: it takes the binding, so the
    // ready screen and menu bar name it.
    choices.setChoice(.dictate(style: casual.id.uuidString), for: .leftControl)
    #expect(bindings.bound == .leftControl)
    #expect(bindings.dictationKey == .leftControl)
    #expect(bindings.choice(for: .leftControl) == .dictate(style: casual.id.uuidString))
    #expect(bindings.action(for: .rightCommand) == .off)
  }

  @Test("a corrupt value or an unknown keycode binds nothing new")
  func corruptOrUnknownDecodesToNothing() {
    #expect(TriggerKeyMap.decode("not json").isEmpty)
    #expect(TriggerKeyMap.decode(#"{"12":"current","x":"current"}"#).isEmpty)
    #expect(TriggerKeyMap.decode(#"{"61":"current"}"#) == [.rightOption: "current"])
  }

  @Test("a row shows Off, the main window's style, a style that still exists, read or ask")
  func rowChoice() {
    func bindings(_ raw: String) -> TriggerKeyBindings {
      TriggerKeyBindings(boundKeyCode: 54, choicesRaw: raw, activationRaw: "")
    }
    let styled = bindings(#"{"61":"\#(casual.id.uuidString)","63":"\#(formal.id.uuidString)"}"#)
    #expect(styled.choice(for: .rightCommand, profiles: [casual]) == .dictate)
    #expect(styled.choice(for: .rightOption, profiles: [casual]) == .dictate(style: casual.id.uuidString))
    // Formal was deleted: the row shows what a press now does.
    #expect(styled.choice(for: .function, profiles: [casual]) == .dictate)
    #expect(bindings("").choice(for: .function, profiles: []) == .off)
    #expect(bindings("").choice(for: .leftOption, profiles: []) == .readAloud)
    let base = bindings(#"{"63":"\#(StyleProfileStore.defaultStyleID)","59":"ask"}"#)
    #expect(base.choice(for: .function, profiles: []) == .dictate(style: StyleProfileStore.defaultStyleID))
    #expect(base.choice(for: .leftControl, profiles: []) == .ask)
  }

  @Test("one mode for every key: the shared slot, tap or hold when unset")
  func sharedActivation() {
    choices.setChoice(.dictate(style: casual.id.uuidString), for: .rightOption)
    #expect(bindings.activation == .tapOrHold)
    TriggerActivationStore(defaults: defaults).setActivation(.hold)
    #expect(bindings.activation == .hold)
    #expect(bindings.enabledKeys == [.rightCommand, .rightOption, .leftOption])
  }

  @Test("an action row's key: it alone holds the action, and the key gives up its old one")
  func assignMovesTheAction() {
    // Left ⌃ takes reading aloud from left ⌥, which turns off.
    choices.assign(.leftControl, to: .readAloud)
    #expect(bindings.action(for: .leftControl) == .readAloud)
    #expect(bindings.action(for: .leftOption) == .off)
    // Left ⌃ moves on to asking; nothing reads aloud any more.
    choices.assign(.leftControl, to: .ask)
    #expect(bindings.action(for: .leftControl) == .ask)
    #expect(!TriggerKey.allCases.contains { bindings.action(for: $0) == .readAloud })
    // No key asks.
    choices.assign(nil, to: .ask)
    #expect(bindings.action(for: .leftControl) == .off)
  }

  @Test("Dictate's key becomes the bound key, and Dictate can be set to None")
  func assignDictation() {
    _ = formalSelected()
    choices.assign(.function, to: .dictate)
    #expect(bindings.bound == .function)
    #expect(bindings.action(for: .rightCommand) == .off)
    // A styled dictation key keeps the binding where it is.
    choices.assign(.rightOption, to: .dictate(style: casual.id.uuidString))
    #expect(bindings.bound == .function)
    choices.assign(nil, to: .dictate)
    #expect(bindings.dictatingKeys == [.rightOption], "Right ⌥ still dictates")
    #expect(bindings.bound == .rightOption)
    // None for the last one: nothing dictates, and right ⌥ is free.
    choices.assign(nil, to: .dictate(style: casual.id.uuidString))
    #expect(bindings.dictationKey == nil)
    #expect(bindings.enabledKeys == [.leftOption])
    // The only dictating key can take another action too.
    choices.assign(.function, to: .dictate)
    choices.assign(.function, to: .readAloud)
    #expect(bindings.action(for: .function) == .readAloud)
    #expect(bindings.action(for: .leftOption) == .off)
    #expect(bindings.dictationKey == nil)
  }

  @Test("None and reassignment release keys that fell back to the current style after deletion")
  func reassignDeletedStyleKey() {
    let store = formalSelected()
    choices.assign(.rightOption, to: .dictate(style: casual.id.uuidString))
    choices.assign(.leftControl, to: .dictate(style: formal.id.uuidString))
    store.remove(id: casual.id)
    #expect(bindings.choice(for: .rightOption, profiles: store.profiles) == .dictate)

    choices.assign(.leftCommand, to: .dictate)
    #expect(bindings.dictationKey == .leftCommand)
    #expect(bindings.dictatingKeys == [.leftCommand, .leftControl])
    store.remove(id: formal.id)
    choices.assign(nil, to: .dictate)
    #expect(bindings.dictatingKeys.isEmpty)
    #expect(bindings.dictationKey == nil)
  }

  @Test("releaseDeletedStyle unbinds extra keys referencing a deleted style and preserves the sole dictation key")
  func releaseDeletedStyleUnbindsExtraKeys() {
    let store = formalSelected()
    choices.assign(.rightOption, to: .dictate(style: casual.id.uuidString))
    store.remove(id: casual.id)
    choices.releaseDeletedStyle(id: casual.id)
    #expect(bindings.action(for: .rightOption) == .off)
    #expect(bindings.dictatingKeys == [.rightCommand])

    // When the deleted style was held by the only dictating key, it stays `.dictate`.
    choices.assign(nil, to: .dictate)
    choices.assign(.leftControl, to: .dictate(style: formal.id.uuidString))
    store.remove(id: formal.id)
    choices.releaseDeletedStyle(id: formal.id)
    #expect(bindings.choice(for: .leftControl) == .dictate)
    #expect(bindings.dictatingKeys == [.leftControl])
  }
}

extension TriggerKeyStyleTests {
  @Test("every key presses under the one mode, and a new mode applies to the next press of any key")
  func routerAppliesTheSharedMode() {
    let command = TriggerKey.rightCommand.keyCode
    let left = TriggerKey.leftCommand.keyCode
    var router = DictationKeyRouter(keys: [command, left], activation: .tap)
    // Under tap, even a long press latches.
    #expect(router.handle(.down(left), at: .zero) == .start)
    #expect(router.handle(.up(left), at: .seconds(3)) == .latch)
    #expect(router.handle(.down(left), at: .seconds(4)) == .ignore)
    #expect(router.handle(.up(left), at: .seconds(5)) == .stop)
    // Switched to hold while idle: the other key's short press now stops.
    let discarded = router.rebind(keys: [command, left], activation: .hold)
    #expect(!discarded)
    #expect(router.handle(.down(command), at: .seconds(6)) == .start)
    #expect(router.handle(.up(command), at: .seconds(6) + .milliseconds(100)) == .stop)
  }

  @Test("turning another key on or off keeps a live recording; changing the mode discards it")
  func rebindMidRecording() {
    let command = TriggerKey.rightCommand.keyCode
    let left = TriggerKey.leftCommand.keyCode
    var router = DictationKeyRouter(keys: [command, left], activation: .tap)
    _ = router.handle(.down(command), at: .zero)
    _ = router.handle(.up(command), at: .milliseconds(100))
    let other = router.rebind(keys: [command], activation: .tap)
    #expect(!other)
    let mode = router.rebind(keys: [command], activation: .hold)
    #expect(mode)
  }

  @Test("a mode change under a held key discards its press, and its release is ignored")
  func rebindModeWhileHeld() {
    let command = TriggerKey.rightCommand.keyCode
    var router = DictationKeyRouter(keys: [command], activation: .tap)
    #expect(router.handle(.down(command), at: .zero) == .start)
    let discarded = router.rebind(keys: [command], activation: .hold)
    #expect(discarded)
    // The release belongs to the discarded press, not a new one.
    #expect(router.handle(.up(command), at: .milliseconds(300)) == .ignore)
    // The next press resolves under hold: a quick release stops.
    #expect(router.handle(.down(command), at: .seconds(1)) == .start)
    #expect(router.handle(.up(command), at: .seconds(1) + .milliseconds(100)) == .stop)
  }

  @Test("each trigger key's own flag bit reads as down, and another key's doesn't")
  func flagsReadPerKey() throws {
    for key in TriggerKey.allCases {
      let flags = try #require(Self.pressedFlags[key])
      let down = DictationKeyRouter.Event.fromFlags(keyCode: key.keyCode, rawFlags: flags)
      let up = DictationKeyRouter.Event.fromFlags(keyCode: key.keyCode, rawFlags: 0x100)
      #expect(down == .flagsChanged(keyCode: key.keyCode, triggerFlagIsOn: true))
      #expect(up == .flagsChanged(keyCode: key.keyCode, triggerFlagIsOn: false))
    }
    // Right ⌥ released while right ⌘ is still held: ⌥'s event must read as up.
    let option = TriggerKey.rightOption.keyCode
    let commandHeld = try #require(Self.pressedFlags[.rightCommand])
    let optionUp = DictationKeyRouter.Event.fromFlags(keyCode: option, rawFlags: commandHeld)
    #expect(optionUp == .flagsChanged(keyCode: option, triggerFlagIsOn: false))
  }

  @Test("a router built from the bindings fires for every key that does something")
  func routerFromBindingsFires() throws {
    choices.setChoice(.dictate(style: casual.id.uuidString), for: .rightOption)
    choices.setChoice(.dictate, for: .function)
    var router = DictationKeyRouter(keys: Set(bindings.enabledKeys.map(\.keyCode)), activation: bindings.activation)
    for (index, key) in [TriggerKey.rightOption, .function, .rightCommand].enumerated() {
      let start = Duration.seconds(index * 10)
      let flags = try #require(Self.pressedFlags[key])
      let down = DictationKeyRouter.Event.fromFlags(keyCode: key.keyCode, rawFlags: flags)
      #expect(router.handle(down, at: start) == .start)
      #expect(router.activeKeyCode == key.keyCode)
      let up = DictationKeyRouter.Event.fromFlags(keyCode: key.keyCode, rawFlags: 0x100)
      #expect(router.handle(up, at: start + .seconds(2)) == .stop)
    }
  }

  @Test("a key's style shapes one dictation and never moves the selection")
  func pressStyleOverridesWithoutPersisting() {
    let store = formalSelected()
    choices.setChoice(.dictate(style: casual.id.uuidString), for: .rightOption)
    choices.setChoice(.dictate(style: StyleProfileStore.defaultStyleID), for: .function)
    let formalStyle = PressStyle(instructions: "no contractions", name: "Formal", rewrite: .smart)
    #expect(PressStyle(source: .mainWindow, defaults: defaults) == formalStyle)
    #expect(PressStyle(source: .key(.rightCommand), defaults: defaults) == formalStyle)
    #expect(
      PressStyle(source: .key(.rightOption), defaults: defaults)
        == PressStyle(instructions: "keep it breezy", name: "Casual", rewrite: .smart))
    #expect(store.profile(for: nil) == formal)
    // Default styling: nothing appended, no row named, the rewrite still asked for.
    #expect(
      PressStyle(source: .key(.function), defaults: defaults)
        == PressStyle(instructions: nil, name: nil, rewrite: .smart))
  }

  @Test("with enhanced transcripts off a style still rides the request but names no row")
  func enhancedOffNamesNothing() {
    _ = formalSelected()
    defaults.set(false, forKey: SettingSwitch.Kind.enhancedTranscripts.defaultsKey)
    #expect(
      PressStyle(source: .mainWindow, defaults: defaults)
        == PressStyle(instructions: "no contractions", name: nil, rewrite: nil))
  }

  @Test("a mapped style since deleted falls back to the main window's selection")
  func deletedStyleFallsBackToSelection() {
    let store = formalSelected()
    #expect(store.profile(for: UUID().uuidString) == formal)
    #expect(store.profile(for: TriggerKeyChoice.mainWindowStyle) == formal)
  }
}
