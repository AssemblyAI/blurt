import BlurtAssemblyAI
import BlurtEngine
import SwiftUI

/// How read-aloud sounds — voice, speed, and skipping jargon
/// (`ReadAloudStyleStore`) — for every key that reads aloud or answers. The
/// Read Aloud tab's one section. The
/// router reads the same defaults at each press, so a change applies to the
/// next one. Always editable, even with no key reading aloud or asking:
/// greying them out read as broken rather than as "bind a key first".
struct ReadAloudSection: View {
  var coordinator: AppCoordinator

  @AppStorage(ReadAloudStyleStore.speedDefaultsKey)
  private var speed = ReadAloudStyleStore.defaultSpeed
  @AppStorage(ReadAloudStyleStore.voiceDefaultsKey)
  private var voiceID = ReadAloudVoice.assemblyAIDefaultID
  @AppStorage(ReadAloudStyleStore.skipsJargonDefaultsKey)
  private var skipsJargon = ReadAloudStyleStore.defaultSkipsJargon

  /// The picker reads the stored speed through the same snap the press does, so
  /// a `defaults write` value off the list shows as the speed that will play.
  /// Picking a speed plays the sample at it, as picking a voice does.
  private var speedSelection: Binding<Double> {
    Binding(
      get: { ReadAloudStyleStore.nearestChoice(to: speed) },
      set: { newValue in
        speed = newValue
        coordinator.previewReadAloud()
      }
    )
  }

  /// Same idea for the voice: a stored id the provider doesn't list shows as
  /// its default voice, which is what the press will speak with
  /// (`ReadAloudVoice.assemblyAIVoice(id:)`, the resolution the synthesizer makes).
  /// Picking one plays a sample, as the cue-sound picker does.
  private var voiceSelection: Binding<String> {
    Binding(
      get: { ReadAloudVoice.assemblyAIVoice(id: voiceID).id },
      set: { newValue in
        voiceID = newValue
        coordinator.previewReadAloud()
      }
    )
  }

  var body: some View {
    Section {
      voicePicker
      speedPicker
      skipsJargonToggle
    } header: {
      Text("Speech")
    } footer: {
      if !coordinator.canPreviewReadAloud {
        Text("To preview a voice, connect to AssemblyAI in the General tab.")
      } else {
        Text("Blurt uses this voice and speed to read selected text and answers aloud.")
      }
    }
    .onDisappear { coordinator.stopReadAloudPreview() }
  }

  private var voicePicker: some View {
    PickerSettingRow(
      title: "Voice",
      systemImage: "person.wave.2",
      accessibilityID: UITestIdentifiers.readAloudVoicePicker,
      preview: SettingsPreviewButton(
        title: "Preview voice at the selected speed",
        isEnabled: coordinator.canPreviewReadAloud,
        action: coordinator.previewReadAloud
      ),
      selection: voiceSelection
    ) {
      ForEach(ReadAloudVoice.assemblyAI) { voice in
        Text(voice.label).tag(voice.id)
      }
    }
  }

  private var speedPicker: some View {
    PickerSettingRow(
      title: "Speed",
      systemImage: "hare",
      accessibilityID: UITestIdentifiers.readAloudSpeedPicker,
      selection: speedSelection
    ) {
      ForEach(ReadAloudStyleStore.speedChoices, id: \.self) { choice in
        Text(ReadAloudStyleStore.speedLabel(choice)).tag(choice)
      }
    }
  }

  private var skipsJargonToggle: some View {
    SettingLabel(
      title: "Skip technical text",
      systemImage: "text.badge.minus",
      subtitle: "Skip code, links, and long numbers when reading aloud."
    )
    .toggle(isOn: $skipsJargon)
    .accessibilityIdentifier(UITestIdentifiers.readAloudSkipsJargonToggle)
  }
}
