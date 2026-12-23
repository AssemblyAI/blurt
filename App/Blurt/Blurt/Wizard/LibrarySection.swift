import BlurtEngine
import Combine
import SwiftUI

/// The ready screen's Library: every saved recording, dictation, file and
/// spoken answer, searchable, filtered by kind, and grouped under day headings.
/// The key legend leads an inset list. A click selects a row, double-click or Return opens
/// it, ⌘C copies, Delete asks to delete, arrows move; its ⋯ menu and the
/// contextual menu hold the rest, and ⌘F searches.
struct LibrarySection<Header: View>: View {
  /// Give each day a single flat surface, leaving the native selection visible beneath it.
  private struct RowBackground: View {
    @Environment(\.backgroundProminence)
    private var prominence
    let isFirst: Bool
    let isLast: Bool
    let isInactiveSelection: Bool

    var body: some View {
      // Match the inset list's selection so pressing an end row keeps the same outline.
      let selectionRadius: CGFloat = 8
      let top = isFirst ? selectionRadius : 0
      let bottom = isLast ? selectionRadius : 0
      UnevenRoundedRectangle(
        topLeadingRadius: top, bottomLeadingRadius: bottom, bottomTrailingRadius: bottom, topTrailingRadius: top
      )
      .fill(Color(nsColor: .textBackgroundColor))
      .overlay(alignment: .bottom) {
        if !isLast { Divider().padding(.horizontal, 16) }
      }
      .padding(.horizontal, 10)
      // Prominence changes with the text on mouse-down. The selection binding
      // catches up on mouse-up and identifies the gray, unfocused selection.
      .opacity(prominence == .increased || isInactiveSelection ? 0 : 1)
    }
  }

  // Align the day headings to Keys and leave the outer inset to the list.
  private static var margins: EdgeInsets {
    EdgeInsets(top: 8, leading: 0, bottom: 8, trailing: 0)
  }
  private static var headingInsets: EdgeInsets {
    EdgeInsets(top: 4, leading: 4, bottom: 6, trailing: 4)
  }
  private static var rowInsets: EdgeInsets {
    EdgeInsets(top: 10, leading: 10, bottom: 10, trailing: 8)
  }

  var coordinator: AppCoordinator
  /// The key that dictates, or nil when none does.
  let triggerKey: TriggerKey?
  let activation: TriggerActivation

  /// The toolbar's search (`ReadyView`).
  let query: String
  /// The toolbar's Filter menu (`ReadyView`).
  let filter: LibraryFilter
  @FocusState.Binding var focus: ReadyView.LibraryFocus?
  /// What leads the list, above the first day: the window's key legend.
  @ViewBuilder var header: Header
  @State private var selection: SavedTranscript.ID?
  @Environment(\.appearsActive)
  private var appearsActive
  @State private var renaming: SavedTranscript?
  @State private var pendingDelete: SavedTranscript?
  /// The history, filtered and under its day headings: rebuilt only when the
  /// history, the filter or the search changes — not on every selection
  /// change or play/stop, which also redraw this view, and which would
  /// otherwise re-run a full-text search across every saved transcript.
  @State private var days: [LibraryDay] = []
  /// The search `days` was last built for — what the empty-list message
  /// describes, so it can't run ahead of the list during the typing pause.
  @State private var shownQuery: String?
  /// Each entry's row details, kept while what they were worked out from is
  /// unchanged (`LibraryDetails`).
  @State private var details = LibraryDetails()

  private var model: TranscriptsModel { coordinator.transcripts }

  /// The search, trimmed; nil when there's nothing to search for.
  private var trimmedQuery: String? { query.trimmedNonEmpty() }

  var body: some View {
    List(selection: $selection) {
      Section {
        header
          .listRowInsets(Self.margins)
          .listRowBackground(Color.clear)
          .listRowSeparator(.hidden)
          .selectionDisabled()
      }
      if days.isEmpty {
        emptyMessage
          .frame(maxWidth: .infinity, minHeight: 220)
          .listRowInsets(Self.margins)
          .listRowSeparator(.hidden)
          .selectionDisabled()
      }
      dayRows
    }
    .listStyle(.inset)
    .focused($focus, equals: .list)
    // Escape dismisses toolbar search without giving the first responder
    // back to the list. Leave an inline recording editor in control.
    .onChange(of: focus) { previous, current in
      if previous == .search, current == nil, model.state == .idle, renaming == nil {
        focus = .list
      }
    }
    .listSectionSeparator(.hidden)
    .scrollContentBackground(.hidden)
    .accessibilityIdentifier(UITestIdentifiers.recentList)
    .contextMenu(forSelectionType: SavedTranscript.ID.self) { ids in
      if let entry = entry(id: ids.first) {
        actions(for: entry)
      }
    } primaryAction: { ids in
      // Double-click and Return.
      if let entry = entry(id: ids.first) { model.open(entry) }
    }
    // A nil action dims Edit › Copy: with nothing selected, or a recording
    // kept without a transcript (no text yet), ⌘C has nothing to copy, and an
    // enabled item that does nothing is worse than a dimmed one.
    .onCopyCommand(
      perform: entry(id: selection).flatMap { $0.needsTranscription ? nil : $0 }.map { entry in
        {
          AccessibilityNotification.Announcement("Copied").post()
          // `NSItemProvider(object:)` takes an `NSItemProviderWriting` class, which
          // `String` isn't, so the bridged reference type is the only way in.
          // swiftlint:disable:next legacy_objc_type
          return [NSItemProvider(object: entry.text as NSString)]
        }
      }
    )
    .onDeleteCommand { pendingDelete = entry(id: selection) }
    .focusedSceneValue(\.renameRecording, renameSelection)
    .onChange(of: model.history, initial: true) {
      details.update(from: model.history, kindName: \.name)
      refresh()
    }
    // Re-headed at midnight, so "Today" doesn't keep yesterday's entries when
    // the window stays open overnight.
    .onReceive(NotificationCenter.default.publisher(for: .NSCalendarDayChanged).receive(on: RunLoop.main)) { _ in
      refresh()
    }
    .onChange(of: filter) { refresh() }
    // The search waits for a pause in typing: each pass is a full-text match
    // across every saved transcript, on the main thread.
    .task(id: query) {
      guard (try? await Task.sleep(for: .milliseconds(150))) != nil else {
        return
      }
      refresh()
    }
    .deleteConfirmation(for: $pendingDelete, model: model) { deleted in
      // The next row takes the selection, as Mac lists do, so Delete can
      // carry on down the list.
      if selection == deleted.id { selection = days.selection(afterDeleting: deleted.id) }
    }
  }

  /// Every day's heading followed by its rows.
  private var dayRows: some View {
    ForEach(days) { day in
      // The day as an ordinary row, not a section header: those stay pinned
      // to the top as the list scrolls, and these headings scroll with it.
      Text(day.title)
        .font(.headline)
        .padding(.top, 8)
        .listRowInsets(Self.headingInsets)
        .listRowBackground(Color.clear)
        .listRowSeparator(.hidden)
        .selectionDisabled()
        .accessibilityAddTraits(.isHeader)
      ForEach(day.rows, id: \.entry.id) { row in
        let entry = row.entry
        HistoryRow(
          entry: entry,
          details: row.details,
          dayTitle: day.title,
          actions: actions(for: entry),
          renaming: $renaming,
          model: model
        )
        .tag(entry.id)
        .listRowInsets(Self.rowInsets)
        .listRowBackground(
          RowBackground(
            isFirst: entry.id == day.rows.first?.entry.id,
            isLast: entry.id == day.rows.last?.entry.id,
            isInactiveSelection: selection == entry.id && (focus != .list || !appearsActive)
          )
        )
        .listRowSeparator(.hidden)
      }
    }
  }

  @ViewBuilder private var emptyMessage: some View {
    if model.history.isEmpty {
      emptyPrompt
    } else if let shownQuery {
      EmptyListMessage(
        title: "No results for \u{201C}\(shownQuery)\u{201D}",
        systemImage: "magnifyingglass",
        hint: "Check the spelling or try a different search."
      )
    } else {
      EmptyListMessage(title: filter.emptyTitle, systemImage: filter.systemImage, hint: filter.emptyHint)
    }
  }

  private var dictateLine: String {
    // Spelled out: VoiceOver may skip or read out "›" by punctuation setting.
    guard let triggerKey else {
      return "Choose a dictation key in the Keys tab of Settings."
    }
    return "Click in a text field, then \(activation.startVerb) \(triggerKey.spokenName) to dictate."
  }

  /// The first-run prompt, naming both things this list will hold: a
  /// dictation (click a field, press the key) and a transcript (Record, or
  /// drop a file).
  private var emptyPrompt: some View {
    VStack(spacing: 8) {
      Image(systemName: "waveform")
        .font(.system(size: 32, weight: .medium))
        .foregroundStyle(BlurtBrand.accent)
        .padding(.bottom, 6)
        .accessibilityHidden(true)
      Text(dictateLine)
        .font(.headline)
      Text("Click \(Image(systemName: "record.circle")) Record or drop an audio or video file here.")
        .font(.callout)
        .foregroundStyle(.secondary)
        .accessibilityLabel("Click Record or drop an audio or video file here.")
    }
    .multilineTextAlignment(.center)
    .fixedSize(horizontal: false, vertical: true)
    .accessibilityElement(children: .combine)
    .accessibilityAddTraits(.isStaticText)
    .accessibilityIdentifier(UITestIdentifiers.recentEmptyPrompt)
  }

  private var renameSelection: RecordingNameField.Request? {
    guard model.state == .idle, renaming == nil, let entry = entry(id: selection), entry.kind == .recording else {
      return nil
    }
    return RecordingNameField.Request(entry: entry, destination: $renaming)
  }

  private func refresh() {
    let cache = details
    let shown = filter.entries(in: model.history, matching: query)
    days = LibraryDay.group(shown, now: .now) { cache[$0.id] ?? LibraryDay.details(of: $0, kindName: \.name) }
    shownQuery = trimmedQuery
    // A selection the filter or search now hides is dropped, so Delete and
    // ⌘C can't act on an entry that isn't on screen.
    if let selected = selection, !days.lists(selected) { selection = nil }
  }

  private func entry(id: SavedTranscript.ID?) -> SavedTranscript? {
    id.flatMap { id in model.history.first { $0.id == id } }
  }

  private func actions(for entry: SavedTranscript) -> EntryActions {
    EntryActions(
      entry: entry,
      model: model,
      rename: {
        selection = entry.id
        renaming = entry
      },
      delete: { pendingDelete = entry }
    )
  }
}

extension FocusedValues {
  /// Puts the cursor in the focused window's history search: what Edit › Find
  /// (⌘F) calls. Nil — and the menu item disabled — in a window without one.
  @Entry var focusHistorySearch: FocusState<ReadyView.LibraryFocus?>.Binding?
  /// Opens the focused window's file panel to transcribe a file: what File ›
  /// Open… (⌘O) calls. Nil — and the menu item disabled — in a window without
  /// one.
  @Entry var importAudioFile: Binding<Bool>?
}
