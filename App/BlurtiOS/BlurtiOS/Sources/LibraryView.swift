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
  @State private var details = LibraryDetails()
  @State private var deleting: SavedTranscript?

  var body: some View {
    NavigationStack {
      content
        .navigationTitle("Library")
        .onChange(of: library.entries, initial: true) {
          // The same cache as on Mac. Search never recounts words.
          details.update(from: library.entries) { _ in "" }
        }
        .toolbar { libraryToolbar }
        .navigationDestination(isPresented: $composing) {
          VoiceNoteEditor { text in
            library.saveNote(text)
            query = ""
          }
        }
        .navigationDestination(for: UUID.self) { id in
          if let entry = library.entries.first(where: { $0.id == id }) {
            DictationDetail(entry: entry) { library.delete(id) }
          }
        }
        .alert(
          "Delete Dictation?",
          isPresented: Binding(get: { deleting != nil }, set: { if !$0 { deleting = nil } }),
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
      .accessibilityHint("Opens a text box for typing or dictating a note.")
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
        Text("Voice notes and dictations from the Blurt keyboard appear here.")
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
        .searchable(text: $query, placement: .navigationBarDrawer(displayMode: .always), prompt: "Search dictations")
    }
  }

  private var history: some View {
    let matches = LibraryFilter.dictations.entries(in: library.entries, matching: query)
    let days = LibraryDay.group(matches, now: Date()) { entry in
      let time = entry.date.formatted(date: .omitted, time: .shortened)
      guard let summary = details[entry.id], !summary.isEmpty else {
        return time
      }
      return summary + " · " + time
    }
    return List {
      ForEach(days) { day in
        Section(day.title) {
          ForEach(day.rows, id: \.entry.id) { row in
            NavigationLink(value: row.entry.id) {
              DictationPreview(
                text: DictationLibrary.preview(
                  row.entry.text, matching: query, startAtMatch: typeSize.isAccessibilitySize
                ),
                metadata: Text(row.details),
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
}
