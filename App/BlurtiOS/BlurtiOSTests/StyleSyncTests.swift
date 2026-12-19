import BlurtEngine
import Foundation
import Testing

@testable import BlurtiOSCore

@Suite("Style picker: the app's styles out to the keyboard, its pick back")
struct StyleSyncTests {
  /// This test's own App Group and app defaults: fresh each test, since Swift
  /// Testing runs every test on a new instance of the suite.
  let store = SharedStore.scratch()
  let defaults = freshDefaults()

  private var styles: StyleProfileStore { StyleProfileStore(defaults: defaults) }

  /// Two styles in the app's defaults, Casual first; nothing picked yet.
  private func twoStyles() -> (casual: StyleProfile, email: StyleProfile) {
    let casual = StyleProfile(name: "Casual", instructions: "lowercase, no punctuation")
    let email = StyleProfile(name: "Email", instructions: "formal")
    styles.profiles = [casual, email]
    return (casual, email)
  }

  /// A ready keyboard over this test's store, with the app's menu read.
  private func keyboard() -> KeyboardModel {
    let model = KeyboardRig(store: store).model
    model.readStyleMenu()
    return model
  }

  @Test("standalone dictation uses the same style and script rules as an app session")
  func standaloneStyle() {
    let profile = StyleProfile(name: "Brief", instructions: "  Be brief.  ")
    styles.profiles = [profile]
    OutputScriptStore(defaults: defaults).script = .roman
    for enabled in [false, true] {
      defaults.set(enabled, forKey: SettingSwitch.Kind.enhancedTranscripts.defaultsKey)
      let style = KeyboardPreferences(defaults: defaults).style(id: profile.id.uuidString)
      #expect(style.instructions == "Be brief.")
      #expect(style.name == (enabled ? "Brief" : nil))
      #expect(style.script == (enabled ? .roman : .native))
      #expect((style.rewrite != nil) == enabled)
    }
  }

  @Test("the menu lists Default first, then each style in order, and names the one a press would use")
  func menuMirrorsTheStore() {
    let (casual, email) = twoStyles()
    let unset = StyleMenu(profiles: styles.profiles, activeRaw: "")
    #expect(unset.items.map(\.name) == ["Default", "Casual", "Email"])
    // Never picked: the first style, as `StyleProfileStore.active` resolves it.
    #expect(unset.active.name == "Casual")
    let picked = StyleMenu(profiles: styles.profiles, activeRaw: email.id.uuidString)
    #expect(picked.active.id == email.id.uuidString)
    let off = StyleMenu(profiles: styles.profiles, activeRaw: StyleProfileStore.defaultStyleID)
    #expect(off.active.name == "Default")
    #expect(unset.hasChoices)
    #expect(!StyleMenu(profiles: [], activeRaw: "").hasChoices)
    #expect(unset.choosing(casual.id.uuidString).activeID == casual.id.uuidString)
    #expect(unset.choosing("not-a-style") == unset)
    let stale = StyleMenu.Item(id: unset.activeID, name: "Old name")
    let repeated = StyleMenu(items: unset.items + [stale], activeID: unset.activeID)
    #expect(repeated.active.name == "Casual")
  }

  @Test("publishing writes the menu and signals only when it changed")
  func publishOnlyOnChange() {
    _ = twoStyles()
    #expect(StyleSync.publish(from: defaults, to: store))
    #expect(store.styleMenu?.items.count == 3)
    #expect(!StyleSync.publish(from: defaults, to: store))
    styles.activateDefault()
    #expect(StyleSync.publish(from: defaults, to: store))
    #expect(store.styleMenu?.active.name == "Default")
  }

  @Test("the app applies a pick: it becomes the active style, the pick is cleared, the menu republished")
  func applyChoiceActivates() {
    let (_, email) = twoStyles()
    StyleSync.publish(from: defaults, to: store)
    store.styleChoice = StyleChoice(id: email.id.uuidString)
    #expect(StyleSync.applyChoice(from: store, to: defaults))
    #expect(defaults.string(forKey: StyleProfileStore.activeDefaultsKey) == email.id.uuidString)
    #expect(store.styleChoice == nil)
    #expect(store.styleMenu?.active.name == "Email")
    // Nothing pending: nothing to do.
    #expect(!StyleSync.applyChoice(from: store, to: defaults))
  }

  @Test("a pick of Default turns the styles off; a pick of a deleted style changes nothing")
  func applyChoiceDefaultAndDeleted() {
    let (casual, _) = twoStyles()
    store.styleChoice = StyleChoice(id: StyleProfileStore.defaultStyleID)
    StyleSync.applyChoice(from: store, to: defaults)
    #expect(store.styleMenu?.active.name == "Default")
    styles.activate(casual)
    store.styleChoice = StyleChoice(id: UUID().uuidString)
    StyleSync.applyChoice(from: store, to: defaults)
    #expect(store.styleChoice == nil)
    #expect(defaults.string(forKey: StyleProfileStore.activeDefaultsKey) == casual.id.uuidString)
  }

  @Test("the menu offers Writing Style only with a style beside Default, and nothing without Full Access")
  func pickerNeedsChoices() {
    let model = keyboard()
    // The app has published nothing yet.
    #expect(model.styleMenu == nil)
    #expect(!model.canChooseStyle)
    store.styleMenu = StyleMenu(profiles: [], activeRaw: "")
    model.readStyleMenu()
    #expect(!model.canChooseStyle)
    _ = twoStyles()
    StyleSync.publish(from: defaults, to: store)
    model.readStyleMenu()
    #expect(model.canChooseStyle)
    #expect(model.styleMenu?.active.name == "Casual")
    model.toggleStylePicker()
    model.hasFullAccess = false
    #expect(!model.showsStylePicker)
    model.readStyleMenu()
    #expect(model.styleMenu == nil)
    #expect(!model.stylePickerOpen)
  }

  @Test("An open style picker closes if the last profile disappears or recording starts")
  func pickerBecomesUnavailable() {
    _ = twoStyles()
    StyleSync.publish(from: defaults, to: store)
    let model = keyboard()
    model.toggleStylePicker()
    model.readStyleMenu()
    #expect(model.showsStylePicker)
    store.styleMenu = StyleMenu(profiles: [], activeRaw: "")
    model.readStyleMenu()
    #expect(!model.stylePickerOpen)
    model.toggleStylePicker()
    #expect(!model.stylePickerOpen)

    StyleSync.publish(from: defaults, to: store)
    model.readStyleMenu()
    model.toggleStylePicker()
    #expect(model.showsStylePicker)
    store.write(snapshot(.recording, dictation: UUID()), forKey: BlurtShared.Key.phase)
    model.phaseChanged()
    #expect(!model.canChooseStyle)
    #expect(!model.stylePickerOpen)
  }

  @Test("a pick from the keyboard names the style at once, and reaches the app's next press")
  func keyboardPickRoundTrip() {
    let (_, email) = twoStyles()
    StyleSync.publish(from: defaults, to: store)
    let model = keyboard()
    model.toggleStylePicker()
    #expect(model.showsStylePicker)
    model.chooseStyle(email.id.uuidString)
    #expect(!model.stylePickerOpen)
    #expect(model.styleMenu?.active.name == "Email")
    #expect(store.styleChoice?.id == email.id.uuidString)
    // Read again before the app has applied it: the pick still shows.
    model.readStyleMenu()
    #expect(model.styleMenu?.active.name == "Email")
    StyleSync.applyChoice(from: store, to: defaults)
    // What the engine's next press reads (`PressStyle`): the app's active style.
    let activeRaw = defaults.string(forKey: StyleProfileStore.activeDefaultsKey) ?? ""
    #expect(StyleProfileStore.active(in: styles.profiles, id: activeRaw)?.id == email.id)
    model.readStyleMenu()
    #expect(model.styleMenu?.active.name == "Email")
  }

  @Test("choosing the active style or pressing the mic closes the picker")
  func pickerCloses() {
    let (casual, _) = twoStyles()
    StyleSync.publish(from: defaults, to: store)
    let model = keyboard()
    model.toggleStylePicker()
    model.chooseStyle(casual.id.uuidString)
    #expect(!model.stylePickerOpen)
    #expect(store.styleChoice == nil)
    model.chooseStyle(UUID().uuidString)
    #expect(store.styleChoice == nil)
    #expect(model.styleMenu?.activeID == casual.id.uuidString)
    model.toggleStylePicker()
    model.micDown()
    #expect(!model.stylePickerOpen)
  }

  @Test("the overlay keeps its style picker when a session expires")
  func pickerSurvivesTimeout() {
    _ = twoStyles()
    StyleSync.publish(from: defaults, to: store)
    let model = keyboard()
    model.toggleStylePicker()
    #expect(model.showsStylePicker)
    // The app stops listening: "Tap to open Blurt" takes the bar.
    KeyboardRig.listening(false, in: store)
    model.stateChanged()
    #expect(model.showsStylePicker)
    #expect(model.voiceState.buttonTitle == "Open Blurt")
    model.toggleStylePicker()
    #expect(!model.showsStylePicker)
    model.toggleStylePicker()
    #expect(model.showsStylePicker)
    KeyboardRig.listening(true, in: store)
    model.stateChanged()
    #expect(model.voiceState.buttonTitle == "Start")
    #expect(model.showsStylePicker)
  }
}
