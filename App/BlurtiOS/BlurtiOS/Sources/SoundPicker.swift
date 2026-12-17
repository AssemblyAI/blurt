import BlurtDesign
import BlurtEngine
import SwiftUI

/// One dictation action on iPhone. Like the Mac, a choice previews both
/// chimes and None silences them without disabling haptic feedback.
struct SoundPicker: View {
  let coordinator: DictationCoordinator
  @AppStorage(SoundPackStore.defaultsKey)
  private var selectedID = ""
  @State private var search = ""
  private let catalog = SoundPackCatalog.blurt

  var body: some View {
    NavigationLink {
      List {
        if showsNone {
          Section {
            option(.silent)
          } footer: {
            if search.isEmpty {
              Text("Choose a sound to hear the start and stop cues.").foregroundStyle(BlurtBrand.muted)
            }
          }
        }
        ForEach(catalog.groups, id: \.self) { group in
          let packs = matches(in: group)
          if !packs.isEmpty {
            Section {
              ForEach(packs) { pack in option(pack) }
            } header: {
              Text(group).foregroundStyle(Color.primary)
            }
          }
        }
      }
      .compactForm()
      .overlay {
        if !showsNone, !catalog.groups.contains(where: { !matches(in: $0).isEmpty }) {
          ContentUnavailableView.search(text: search)
        }
      }
      .searchable(text: $search, placement: .navigationBarDrawer(displayMode: .always))
      .navigationTitle("Dictation Sound")
    } label: {
      LabeledContent {
        Text(catalog.fromPersisted(selectedID).label).foregroundStyle(BlurtBrand.muted)
      } label: {
        Label("Dictation Sound", systemImage: "waveform").foregroundStyle(Color.primary)
      }
    }
  }

  private var showsNone: Bool {
    search.isEmpty || SoundPack.silent.label.localizedStandardContains(search)
  }

  private func matches(in group: String) -> [SoundPack] {
    catalog.voices(in: group).filter { pack in
      search.isEmpty || pack.label.localizedStandardContains(search) || group.localizedStandardContains(search)
    }
  }

  private func option(_ pack: SoundPack) -> some View {
    let selected = catalog.fromPersisted(selectedID) == pack
    return Button {
      coordinator.sounds.select(pack)
    } label: {
      HStack {
        Text(pack.label).foregroundStyle(Color.primary)
        Spacer()
        if selected { Image(systemName: "checkmark").accessibilityHidden(true) }
      }
      .contentShape(Rectangle())
    }
    .accessibilityAddTraits(selected ? .isSelected : [])
    .disabled(coordinator.phase == .recording || coordinator.phase == .connecting)
  }
}
