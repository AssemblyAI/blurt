import BlurtDesign
import BlurtEngine
import BlurtiOSCore
import SwiftUI

struct LibraryView: View {
  let library: DictationLibrary
  let showSettings: () -> Void
  @Environment(\.dynamicTypeSize)
  private var typeSize
  @State private var query = ""
  @State private var composing = false
  @State private var mode = EditMode.inactive
  @State private var details = LibraryDetails()
  @State private var deleting: SavedTranscript?

  var body: some View {
    NavigationStack {
      content
        .navigationTitle("Library")
        .onChange(of: library.entries, initial: true) {
          // The empty Library has no Edit button to leave this mode.
          if library.entries.isEmpty { mode = .inactive }
          // The same cache as on Mac. Search never recounts words.
          details.update(from: library.entries) { _ in "" }
        }
        .toolbar { libraryToolbar }
        .environment(\.editMode, $mode)
        .navigationDestination(isPresented: $composing) {
          VoiceNoteEditor { text in
            library.saveNote(text)
            query = ""
          }
        }
        .navigationDestination(for: UUID.self) { id in
          DictationDetail(id: id, library: library)
        }
        .alert(
          "Delete this dictation?",
          isPresented: $deleting.isPresent(),
          presenting: deleting
        ) { entry in
          Button("Delete", role: .destructive) { library.delete(entry.id) }
          Button("Cancel", role: .cancel) {
            // Dismiss the alert without changing the library.
          }
        } message: { entry in
          Text(String(entry.text.prefix(120)))
        }
    }
  }

  @ToolbarContentBuilder private var libraryToolbar: some ToolbarContent {
    if !library.entries.isEmpty {
      ToolbarItem(placement: .topBarLeading) { EditButton() }
    }
    ToolbarItemGroup(placement: .topBarTrailing) {
      if !library.entries.isEmpty { newVoiceNote }
      SettingsButton(action: showSettings)
    }
  }

  private var newVoiceNote: some View {
    Button("New Voice Note", systemImage: "square.and.pencil") { composing = true }
      .accessibilityHint("Opens a new note you can type or dictate.")
      .keyboardShortcut("n", modifiers: .command)
  }

  @ViewBuilder private var content: some View {
    if library.entries.isEmpty {
      ContentUnavailableView {
        Label {
          Text("No Dictations")
        } icon: {
          Image(systemName: "tray").foregroundStyle(.tint).accessibilityHidden(true)
        }
        .fixedSize(horizontal: false, vertical: true)
      } description: {
        Text("Tap New Voice Note or dictate with the Blurt keyboard.")
          .fixedSize(horizontal: false, vertical: true)
          .foregroundStyle(BlurtBrand.muted)
      } actions: {
        newVoiceNote
          .labelStyle(.titleOnly)
          .fixedSize(horizontal: false, vertical: true)
          .controlSize(.large)
          .confirmAction()
      }
    } else {
      history
        .searchable(text: $query, placement: .navigationBarDrawer(displayMode: .always), prompt: "Search Library")
    }
  }

  private var history: some View {
    let matches = LibraryFilter.dictations.entries(in: library.entries, matching: query)
    let days = LibraryDay.group(matches, now: Date()) { details[$0.id] ?? "" }
    return List {
      ForEach(days) { day in
        Section(day.title) {
          ForEach(day.rows, id: \.entry.id) { row in
            NavigationLink(value: row.entry.id) {
              DictationPreview(
                text: DictationLibrary.preview(
                  row.entry.text, matching: query, startAtMatch: typeSize.isAccessibilitySize
                ),
                metadata: Text(metadata(for: row)),
                isSearchResult: !query.isEmpty
              )
            }
          }
          .onDelete { offsets in
            if let index = offsets.first { deleting = day.rows[index].entry }
          }
        }
      }
    }
    .tabContentMargins()
    .overlay {
      if matches.isEmpty { ContentUnavailableView.search(text: query) }
    }
  }

  /// The time is added per row, as it's shown: formatting one for every match
  /// would run on each search keystroke.
  private func metadata(for row: LibraryDay.Row) -> String {
    let time = row.entry.date.formatted(date: .omitted, time: .shortened)
    return row.details.isEmpty ? time : row.details + " · " + time
  }
}
