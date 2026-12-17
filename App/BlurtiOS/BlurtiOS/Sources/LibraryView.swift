import BlurtDesign
import BlurtEngine
import BlurtiOSCore
import SwiftUI

struct LibraryView: View {
  let library: DictationLibrary
  let showSettings: () -> Void
  @State private var query = ""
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
        .toolbar {
          if !library.entries.isEmpty {
            ToolbarItem(placement: .topBarLeading) { EditButton() }
          }
          ToolbarItem(placement: .topBarTrailing) { SettingsButton(action: showSettings) }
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

  @ViewBuilder private var content: some View {
    if library.entries.isEmpty {
      ContentUnavailableView {
        Label("No Dictations", systemImage: "tray")
          .fixedSize(horizontal: false, vertical: true)
      } description: {
        Text("Text is saved on this iPhone.")
          .fixedSize(horizontal: false, vertical: true)
          .foregroundStyle(BlurtBrand.muted)
      }
    } else {
      history
        .searchable(text: $query, prompt: "Search dictations")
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
              Image(systemName: "text.alignleft").foregroundStyle(.secondary).accessibilityHidden(true)
              DictationPreview(
                text: DictationLibrary.preview(row.entry.text, matching: query),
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
