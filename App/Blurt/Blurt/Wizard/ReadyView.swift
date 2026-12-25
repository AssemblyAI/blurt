import BlurtEngine
import SwiftUI
import UniformTypeIdentifiers

/// The main window once setup is complete, shaped like a dictation app's home:
/// Blurt's real work happens outside it, on the keys, so the keys lead — each
/// configured key and what it does, and the style in effect — over a feed of
/// what Blurt has done (the Library). Recording and file import, the one
/// thing done from the window itself, are toolbar buttons beside the Filter
/// menu, Settings and the search.
struct ReadyView: View {
  /// The one page the window pushes: whatever the model has open.
  private enum Route: Hashable { case openItem }
  enum LibraryFocus { case list, search }

  /// The window's height: free between these, as its content scrolls; an
  /// open item takes the same, so the window doesn't jump as it comes and goes.
  private static let minHeight: CGFloat = 420
  private static let idealHeight: CGFloat = 640

  var coordinator: AppCoordinator
  // Observed (not read once) so a change in the separate Settings window —
  // the dictation key, any key's action or mode — re-renders this window's
  // rows live (`ObservedKeyBindings`).
  @ObservedKeyBindings private var bindings

  /// Kept as view state because Settings is a separate scene: its defaults
  /// write can otherwise leave this already-open window displaying the old
  /// pop-up until relaunch. The store posts an explicit change notification
  /// after each list write, and this window reloads through the store so its
  /// decoding and normalization rules remain the single source of truth.
  @State private var profiles = StyleProfileStore().profiles
  /// The toolbar's Filter menu: everything, or one kind of entry.
  @State private var filter = LibraryFilter.all
  /// The toolbar's search and the Library's keyboard focus (⌘F).
  @State private var query = ""
  @FocusState private var focus: LibraryFocus?
  /// The toolbar’s Open panel.
  @State private var isImporting = false
  @AppStorage(StyleProfileStore.activeDefaultsKey)
  private var rawActiveID = ""

  /// The navigation path, bound to the model: a page while it has something
  /// open — an item, a recording, a file going up, which open themselves as
  /// often as a click opens them — and none when it's idle. Popping (back,
  /// or Esc) lets go of it; a file going up carries on in the Library.
  private var path: Binding<[Route]> {
    Binding(
      get: { coordinator.transcripts.state == .idle ? [] : [.openItem] },
      set: { if $0.isEmpty { coordinator.transcripts.dismiss() } }
    )
  }

  var body: some View {
    // The system's push and back, as Journal's entries open.
    NavigationStack(path: path) {
      // Not a button: the window-wide tap below only lets go of the search field, alongside
      // whatever the click does. The button trait would have VoiceOver call
      // the whole window a button.
      // swiftlint:disable:next accessibility_trait_for_button
      home
        .frame(minHeight: Self.minHeight, idealHeight: Self.idealHeight, maxHeight: .infinity)
        .toolbar { toolbarItems }
        // The system's search: its own capsule at the toolbar's trailing
        // edge, widening when clicked into, as Finder's and Mail's do.
        .searchable(text: $query, placement: .toolbar, prompt: "Search Library")
        // The expanded search field can push Filter into the toolbar overflow.
        // Keep the current category visible and editable while searching.
        .searchScopes($filter, activation: .onSearchPresentation) {
          ForEach(LibraryFilter.allCases, id: \.self) { kind in
            Text(kind.title).tag(kind)
          }
        }
        .searchFocused($focus, equals: .search)
        .task {
          // The list can accept focus once AppKit has installed its rows.
          await Task.yield()
          if !Task.isCancelled { focus = .list }
        }
        // A click anywhere in the window's content lets go of the search, as
        // clicking off a field does. Alongside, not instead of, what the
        // click does — an entry still opens, a menu still drops.
        .simultaneousGesture(TapGesture().onEnded { if focus == .search { focus = .list } })
        .navigationDestination(for: Route.self) { _ in
          TranscriptPage(model: coordinator.transcripts, isCapturing: coordinator.isCapturing)
            .frame(minHeight: Self.minHeight, idealHeight: Self.idealHeight, maxHeight: .infinity)
            // A recording holds the page until it's stopped or discarded.
            .navigationBarBackButtonHidden(coordinator.transcripts.isRecordingBusy)
            // Restore keyboard navigation after the page gives up focus.
            .onDisappear {
              // AppKit chooses a first responder as it brings the toolbar
              // back. Return focus to the list after that handoff.
              Task { @MainActor in
                await Task.yield()
                if coordinator.transcripts.state == .idle { focus = .list }
              }
            }
        }
    }
    .frame(width: MainWindow.contentWidth)
    .alert(
      "Recording Audio Is Incomplete",
      isPresented: Bindable(coordinator.transcripts).incompleteRecording
    ) {
      Button("OK", role: .cancel) {
        // Dismiss the warning.
      }
    } message: {
      Text("Blurt kept the available audio and live transcript in the Library. Check your Mac’s free storage.")
    }
    .safeAreaInset(edge: .bottom) {
      if coordinator.transcripts.saveFailed {
        HStack {
          Label("Library changes haven’t been saved.", systemImage: "exclamationmark.triangle")
          Spacer()
          Button("Try Again") { coordinator.transcripts.save() }
        }
        .padding()
        .background(.bar)
      }
    }
    // No rule under the toolbar: the window reads as one surface, the
    // backdrop running up behind the toolbar as Journal's does.
    .toolbarBackgroundVisibility(.hidden, for: .windowToolbar)
    // No title beside the search: it left the field no room to grow when
    // focused, and the toolbar overflowed into a » menu. An open item names
    // itself in its own toolbar. The window keeps its title for the Window
    // menu, Mission Control and accessibility.
    .toolbar(removing: .title)
    // Drop an audio or video file anywhere on the window to transcribe it.
    .audioFileDropTarget(coordinator.transcripts)
    // Edit › Find (⌘F) targets only the Library. A pushed page has no search field.
    .focusedSceneValue(\.focusHistorySearch, canFindInLibrary ? $focus : nil)
    // File › Open… (⌘O), for this window: the toolbar’s Open panel. Not over a
    // recording, which `transcribe(_:)` refuses.
    .focusedSceneValue(\.importAudioFile, coordinator.transcripts.isRecordingBusy ? nil : $isImporting)
    .fileImporter(isPresented: $isImporting, allowedContentTypes: [.audiovisualContent]) { result in
      if case .success(let url) = result { coordinator.transcripts.transcribe(url) }
    }
    // Esc cancels the in-flight dictation — same command the overlay's owner
    // submits (`.cancel`), scoped to this window by living on a button in it.
    // Present through all of capture (not just `.recording`), so Esc during
    // the mic bring-up also cancels rather than beeping.
    .background {
      if coordinator.isCapturing {
        Button("Cancel Dictation") { coordinator.session.submit(.cancel) }
          .keyboardShortcut(.cancelAction)
          .hidden()
      }
    }
    .task {
      for await _ in NotificationCenter.default.notifications(named: StyleProfileStore.profilesDidChangeNotification) {
        profiles = StyleProfileStore().profiles
      }
    }
  }

  private var canFindInLibrary: Bool {
    coordinator.transcripts.state == .idle && !coordinator.transcripts.history.isEmpty
  }

  @ViewBuilder private var home: some View {
    // Decoded and resolved once per render: `body` re-runs on every dictation
    // (the Library is live), and both answers cost a JSON decode. Which
    // style is active is the engine's rule — the stored pointer, `nil` for the
    // Default sentinel, or the first profile when it names nothing — never a
    // second reading here.
    let keys = bindings
    let extraKeys = keys.extraKeys
    let active = StyleProfileStore.active(in: profiles, id: rawActiveID)
    // One list for the whole window: the keys lead it and scroll away with
    // the Library under them, and its scroller is the window's own.
    LibrarySection(
      coordinator: coordinator,
      triggerKey: keys.dictationKey,
      activation: keys.activation,
      query: query,
      filter: filter,
      focus: $focus
    ) {
      VStack(alignment: .leading, spacing: 0) {
        keyHeading(activation: keys.dictationKey == nil && extraKeys.isEmpty ? nil : keys.activation)
        VStack(alignment: .leading, spacing: 0) {
          shortcutRow(keys).keyLegendRow()
          // Every other key given an action in the Keys tab, in its order,
          // each under a faint hairline across the row, pairing each action
          // with its key.
          ForEach(extraKeys, id: \.self) { key in
            KeyDivider()
            assignedKeyRow(key, bindings: keys).keyLegendRow()
          }
          if !profiles.isEmpty {
            KeyDivider()
            StyleRow(profiles: profiles, activeID: active?.id).keyLegendRow()
          }
        }
        .padding(.vertical, 6)
        .background {
          // The inset list’s selection extends six points past its content.
          RoundedRectangle(cornerRadius: 12, style: .continuous)
            .fill(Color(nsColor: .textBackgroundColor).opacity(0.55))
            .padding(.horizontal, -6)
        }
        if !profiles.isEmpty {
          StylesInertNotice()
            .font(.caption)
            .foregroundStyle(.secondary)
            .padding(.horizontal, 10)
        }
      }
    }
    .background(BlurtBrand.backdrop.ignoresSafeArea())
  }

  /// The toolbar: Record and Open leading, as a window's own actions are;
  /// beside the search, the Library's Filter menu and Settings.
  @ToolbarContentBuilder private var toolbarItems: some ToolbarContent {
    let model = coordinator.transcripts
    ToolbarItemGroup(placement: .navigation) {
      Button {
        model.startRecording()
      } label: {
        Label("Record", systemImage: "record.circle")
      }
      // Disabled only while a recording runs or finishes; its Stop lives on
      // its page. Anything else open makes way for it.
      .disabled(!model.canRecord)
      .help(
        model.canRecord
          ? "Record and transcribe audio from your microphone and Mac"
          : "Finish the current recording to start another"
      )
      .accessibilityIdentifier(UITestIdentifiers.transcribeRecordButton)
      Button {
        isImporting = true
      } label: {
        Label("Open…", systemImage: "folder")
      }
      // `transcribe(_:)` refuses while a recording is busy, so the button
      // says so rather than opening a panel that does nothing.
      .disabled(model.isRecordingBusy)
      .help("Open an audio or video file to transcribe it")
      .accessibilityIdentifier(UITestIdentifiers.transcribeBrowseButton)
    }
    ToolbarItem {
      // Mail's Filter button: one kind of entry, or all of them. The icon
      // fills while a filter is on, so a shortened list never looks complete.
      Menu {
        Picker("Show", selection: $filter) {
          ForEach(LibraryFilter.allCases, id: \.self) { kind in
            Label(kind.title, systemImage: kind.systemImage).tag(kind)
          }
        }
        .pickerStyle(.inline)
      } label: {
        if filter == .all || focus == .search {
          Image(
            systemName: filter == .all ? "line.3.horizontal.decrease.circle" : "line.3.horizontal.decrease.circle.fill"
          )
        } else {
          Label(filter.title, systemImage: "line.3.horizontal.decrease.circle.fill")
            .labelStyle(.titleAndIcon)
        }
      }
      .help(filter == .all ? "Filter the Library by type" : "Change the \(filter.title) filter")
      // Keep a stable name when only the symbol fits.
      .accessibilityLabel("Filter")
      // The filled icon says a filter is on; this says it to VoiceOver.
      .accessibilityValue(filter.title)
      .accessibilityIdentifier(UITestIdentifiers.libraryFilterMenu)
    }
    ToolbarItem {
      SettingsLink {
        Label("Settings", systemImage: "slider.horizontal.3")
      }
      .help("Open Blurt settings")
    }
    // The search in a group of its own, apart from Settings.
    ToolbarSpacer(.fixed)
  }

  /// All assigned keys share the same gesture. Each row explains it in detail.
  private func keyHeading(activation: TriggerActivation?) -> some View {
    HStack(alignment: .firstTextBaseline) {
      Text("Keys")
        .font(.headline)
        .accessibilityAddTraits(.isHeader)
      Spacer()
      if let activation {
        Text(activation.label)
          .font(.callout)
          .foregroundStyle(.secondary)
      }
    }
    .padding(.horizontal, 4)
    .padding(.bottom, 6)
  }

  /// Keep Dictate visible even when unassigned, with a way back to Settings.
  @ViewBuilder
  private func shortcutRow(_ keys: TriggerKeyBindings) -> some View {
    if let triggerKey = keys.dictationKey {
      assignedKeyRow(triggerKey, bindings: keys)
    } else {
      SettingRow(title: "Dictate", systemImage: TriggerKeyAction.dictate.systemImage) {
        SettingsLink {
          Text("Choose Key…")
        }
        .buttonStyle(.link)
        .help("Assign a dictation key in Settings › Keys")
        .accessibilityLabel("Choose a dictation key")
        .accessibilityHint("Opens Settings, where you can assign a key in the Keys tab.")
      }
      // Contained, not ignored: the button has to stay reachable.
      .accessibilityElement(children: .contain)
      .accessibilityLabel("Dictate, no key assigned")
    }
  }

  private func assignedKeyRow(_ key: TriggerKey, bindings: TriggerKeyBindings) -> some View {
    let choice = bindings.choice(for: key, profiles: profiles)
    let title = choice.title(in: profiles)
    let symbol = choice.action.systemImage
    let hint = bindings.activation.hint(for: choice.action)
    // A long style name can truncate, while the entire key stays visible.
    return HStack {
      SettingLabel(title: title, systemImage: symbol).lineLimit(1)
      Spacer(minLength: 12)
      KeyCap(key: key)
    }
    .help(hint)
    .accessibilityElement(children: .ignore)
    .accessibilityLabel("\(title): \(key.spokenName). \(hint)")
  }
}

extension View {
  /// A key legend row's padding: room for the hairline between rows.
  func keyLegendRow() -> some View {
    padding(.horizontal, 10).padding(.vertical, 6)
  }
}
