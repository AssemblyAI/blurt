import BlurtEngine
import SwiftUI

/// The Keys tab: one row per action a trigger key can take — dictate (with
/// the main window's style, no custom style, or each profile), read the
/// selection aloud, ask about it, rewrite it, or control the Mac — each with a
/// pop-up choosing the key that does it, or None. Below them, the one tap/hold
/// mode every key is pressed under. Changes are persisted and pushed to the
/// event tap immediately. Each key's start/stop cue is the Sounds tab's
/// (`SoundsSettingsTab`), and how read-aloud's voice sounds the Read Aloud
/// tab's (`ReadAloudSettingsTab`).
///
/// Storage is still keycode → action (`TriggerKeyStyleStore`); these rows are
/// a view of it, so a key does one thing and an action belongs to one key.
/// Reads go through `TriggerKeyBindings` (one decode per render) and writes
/// through the stores, never the raw `@AppStorage` slots: the stores own how a
/// choice and a mode are encoded, and the rules — choosing a key moves it off
/// its old action, and the bound key follows dictation — live in
/// `TriggerKeyStyleStore.assign(_:to:)`, where they are tested. Assigning a
/// raw slot directly would leave the store's write with no production caller,
/// so an encoding change would keep `swift test` green while this view kept
/// writing the old form.
struct KeysSettingsTab: View {
  /// One action row: what it does, and whether it rides the enhanced rewrite
  /// (a custom style, which is disabled with it off). Its icon is its
  /// action's, as on the main window.
  private struct ActionRow: Identifiable {
    let choice: TriggerKeyChoice
    let title: String
    var isStyled = false
    var id: TriggerKeyChoice { choice }

    var pickerName: String {
      if choice == .dictate {
        return "Dictate"
      }
      return isStyled ? "Dictate: \(title)" : title
    }
  }

  let coordinator: AppCoordinator

  @ObservedKeyBindings private var bindings
  @AppStorage(StyleProfileStore.defaultsKey)
  private var profilesRaw = ""
  @AppStorage(RightControlAvailability.defaultsKey)
  private var rightControlSeen = false
  @AppStorage(setting: .enhancedTranscripts)
  private var enhancedTranscripts: Bool

  var body: some View {
    let current = bindings
    let profiles = StyleProfileStore().profiles(decoding: profilesRaw)
    SettingsPane {
      Section {
        ForEach(dictationRows(profiles: profiles)) { row in
          keyRow(row, bindings: current, profiles: profiles)
        }
      } header: {
        Text("Dictation")
      } footer: {
        if !enhancedTranscripts {
          Text("To assign a key to a style, turn on Enhanced transcripts in the Styles tab.")
            .accessibilityIdentifier(UITestIdentifiers.disabledStyleKeys)
        }
      }
      Section {
        ForEach([TriggerKeyChoice.readAloud, .ask, .rewrite, .compose, .command], id: \.self) { choice in
          keyRow(ActionRow(choice: choice, title: choice.action.title), bindings: current, profiles: profiles)
        }
      } header: {
        Text("Other Actions")
      } footer: {
        Text("Assigning a key here replaces its previous action.")
      }
      Section {
        activationPicker(current.activation)
      }
    }
  }

  /// The tap/hold pop-up every key shares.
  private var activation: Binding<TriggerActivation> {
    Binding(
      get: { bindings.activation },
      set: { newValue in
        TriggerActivationStore().setActivation(newValue)
        coordinator.dictationBindingChanged()
      }
    )
  }

  /// Each key's glyph: its row icon on the Sounds tab.
  static func symbol(for key: TriggerKey) -> String {
    switch key {
    case .rightCommand, .leftCommand:
      "command"

    case .rightOption, .leftOption:
      "option"

    case .leftControl, .rightControl:
      "control"

    case .function:
      "globe"
    }
  }

  private func activationPicker(_ mode: TriggerActivation) -> some View {
    PickerSettingRow(
      title: "Key activation",
      systemImage: "hand.tap",
      accessibilityID: UITestIdentifiers.activationPicker,
      subtitle: mode.hint(for: .dictate),
      selection: activation
    ) {
      ForEach(TriggerActivation.allCases, id: \.self) { option in
        Text(option.label).tag(option)
      }
    }
  }

  private func dictationRows(profiles: [StyleProfile]) -> [ActionRow] {
    [
      ActionRow(choice: .dictate, title: "Current writing style"),
      ActionRow(
        choice: .dictate(style: StyleProfileStore.defaultStyleID),
        title: "No custom style",
        isStyled: true
      ),
    ]
      + profiles.map { profile in
        ActionRow(choice: .dictate(style: profile.id.uuidString), title: profile.name, isStyled: true)
      }
  }

  private func keyRow(_ row: ActionRow, bindings: TriggerKeyBindings, profiles: [StyleProfile]) -> some View {
    let holder = TriggerKey.allCases.first { bindings.choice(for: $0, profiles: profiles) == row.choice }
    let locked = row.isStyled && !enhancedTranscripts
    return PickerSettingRow(
      title: row.title,
      systemImage: row.choice.action.systemImage,
      accessibilityID: UITestIdentifiers.actionKeyPicker(row.pickerName),
      pickerLabel: "Key for \(row.pickerName)",
      selection: key(for: row.choice, holder: holder, locked: locked)
    ) {
      Text("None").tag(TriggerKey?.none)
      Divider()
      ForEach(TriggerKey.allCases, id: \.self) { key in
        let entry = RightControlAvailability.menuEntry(for: key, rightControlSeen: rightControlSeen)
        let allowed = entry.isEnabled && (!locked || key == holder)
        Text(entry.title)
          .tag(TriggerKey?.some(key))
          .disabled(!allowed)
          .selectionDisabled(!allowed)
      }
    }
    .disabled(locked && holder == nil)
  }

  /// One action's key pop-up.
  private func key(for choice: TriggerKeyChoice, holder: TriggerKey?, locked: Bool) -> Binding<TriggerKey?> {
    Binding(
      get: { holder },
      set: { newValue in
        if let newValue {
          guard !locked else {
            return
          }
          // A menu picker can still choose an item drawn disabled, so a key the
          // keyboard hasn't shown it has (right ⌃ before a press) is refused here
          // too, and the pop-up keeps its key.
          if !RightControlAvailability.menuEntry(for: newValue, rightControlSeen: rightControlSeen).isEnabled {
            return
          }
        }
        TriggerKeyStyleStore().assign(newValue, to: choice)
        coordinator.dictationBindingChanged()
      }
    )
  }
}
