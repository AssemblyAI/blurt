import BlurtEngine
import SwiftUI

/// The Sounds tab: one row per trigger key that does something, each with its
/// own start/stop cue voice (or None), so two keys never have to sound alike —
/// a read never sounds like a dictation starting unless the user wants it to.
/// A pane of its own after Keys rather than a column there: the key table
/// already fills the window's width. A key set to Off isn't listed, since it
/// has nothing to cue; its voice is kept for when it's turned back on.
///
/// A key with no voice of its own shows, and plays, its action's setting
/// (`TriggerKeySoundStore.soundPack(id:action:catalogs:defaults:)`), so an untouched install
/// sounds as it did before keys had voices. Writes go through the store and
/// then the coordinator, which reloads that key's players and previews the
/// pick; `@AppStorage` only observes, as on `KeysSettingsTab`.
struct SoundsSettingsTab: View {
  let coordinator: AppCoordinator

  @ObservedKeyBindings private var bindings
  @AppStorage(TriggerKeySoundStore.defaultsKey)
  private var soundsRaw = ""
  @AppStorage(StyleProfileStore.defaultsKey)
  private var profilesRaw = ""

  var body: some View {
    let current = bindings
    let keys = TriggerKey.allCases.filter { current.action(for: $0) != .off }
    let ids = TriggerKeySoundStore.soundIDs(decoding: soundsRaw)
    let profiles = StyleProfileStore().profiles(decoding: profilesRaw)
    SettingsPane {
      Section {
        if keys.isEmpty {
          noKeysMessage
        }
        ForEach(keys, id: \.self) { key in
          let choice = current.choice(for: key, profiles: profiles)
          let title = choice.title(in: profiles)
          let sound = selection(for: key, id: ids[key], action: choice.action)
          PickerSettingRow(
            title: title,
            systemImage: KeysSettingsTab.symbol(for: key),
            accessibilityID: UITestIdentifiers.keySoundPicker(key.keyCode),
            subtitle: key.spokenName,
            pickerLabel: "Sound for \(title)",
            preview: SettingsPreviewButton(
              title: "Preview sounds for \(key.fullName)", isEnabled: sound.wrappedValue != .silent
            ) { coordinator.previewKeySound(key) },
            selection: sound
          ) {
            packOptions
          }
        }
      } header: {
        Text("Start and Stop Sounds")
      } footer: {
        if !keys.isEmpty {
          Text("Choose None to turn off sounds for a key. Change key assignments in the Keys tab.")
        }
      }
    }
  }

  private var noKeysMessage: some View {
    EmptyListMessage(
      title: "No Keys Assigned",
      systemImage: "keyboard",
      hint: "Assign a key in the Keys tab, then choose its sounds here."
    )
    .accessibilityIdentifier(UITestIdentifiers.noSoundKeys)
  }

  /// Every picker's options: None, then every voice by synth. One catalog's
  /// voices, so the lists can't drift apart.
  @ViewBuilder private var packOptions: some View {
    Text(SoundPack.silent.label).tag(SoundPack.silent)
    Divider()
    ForEach(SoundPackCatalog.blurt.groups, id: \.self) { group in
      Section(group) {
        ForEach(SoundPackCatalog.blurt.voices(in: group)) { pack in
          Text(pack.label).tag(pack)
        }
      }
    }
  }

  private func selection(for key: TriggerKey, id: String?, action: TriggerKeyAction) -> Binding<SoundPack> {
    Binding(
      get: { TriggerKeySoundStore.soundPack(id: id, action: action, catalogs: .blurt) },
      set: { newValue in
        TriggerKeySoundStore().setSoundID(newValue.id, for: key)
        coordinator.previewKeySound(key)
      }
    )
  }
}
