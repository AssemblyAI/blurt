import Accessibility
import AppKit
import BlurtEngine
import SwiftUI

/// An opened item, pushed over the main window's Library on its
/// `NavigationStack` as an entry opens in Journal: the system's back button
/// leads the toolbar, the item's actions follow as icons — the View menu,
/// Play, Copy (with Copy Transcript under any other view), Show in Finder, Delete — and its title heads the transcript
/// below. Only a recording's name is editable. Back (or Esc outside the
/// editor) returns to the Library. The same page shows a recording as it runs, a
/// file's progress — which carries on in the Library when back leaves it —
/// and why one failed.
struct TranscriptPage: View {
  /// The play button's icon slot: wide enough for the widest of its glyphs.
  private static let playIconSize: CGFloat = 22

  var model: TranscriptsModel
  var isCapturing = false
  @State private var copied = false
  @State private var pendingDelete: SavedTranscript?
  @State private var renaming: SavedTranscript?

  var body: some View {
    Group {
      if case .finished = model.state, case .ready = model.contents[model.selection] {
        // A transcript scrolls as one page with its title, as a note does:
        // the title goes up with the text rather than staying pinned, and the
        // scroller is the window's own.
        ScrollView {
          VStack(alignment: .leading, spacing: 12) {
            titleLine
            if let entry = model.openEntry, entry.isCutShort { CutShortNotice(entry: entry, model: model) }
            facetContent
          }
          .padding(20)
          .frame(maxWidth: .infinity, alignment: .leading)
        }
      } else {
        VStack(alignment: .leading, spacing: 12) {
          titleLine
          status
        }
        .padding(20)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
      }
    }

    .toolbar { toolbarItems }
    .focusedSceneValue(\.renameRecording, renameAction)
    // Esc goes back, as the back button does, wherever focus is — a hidden
    // button rather than `onExitCommand`, which needs the page focused and
    // lost it to the View menu. Not over a recording (`dismiss`).
    .background {
      if !model.isRecordingBusy, renaming == nil, !isCapturing {
        Button("Back") { model.dismiss() }
          .keyboardShortcut(.cancelAction)
          .hidden()
      }
    }
    // The page's replacement is silent otherwise.
    .onChange(of: model.state) { _, state in
      if let announcement = state.announcement { AccessibilityNotification.Announcement(announcement).post() }
    }
    // "Copied" belongs to the text that was copied, not the next view's or entry's.
    .onChange(of: model.selection) { copied = false }
    .onChange(of: model.openEntry?.id) { copied = false }
    .onDisappear { model.stopReading() }
    // Asks first; deleting the open entry slides back to the Library.
    .deleteConfirmation(for: $pendingDelete, model: model)
  }

  /// The title heads the page, as Notes' date line heads a note: in the
  /// toolbar it took the actions' room, pushing them into a » menu. Only where
  /// it says something the text doesn't — a recording's or a file's; a
  /// dictation's or a read's would just repeat the words below it.
  @ViewBuilder private var titleLine: some View {
    let showFacet = model.state == .finished && (model.showsPageTitle || model.selection != .full)
    if model.showsPageTitle || showFacet {
      VStack(alignment: .leading, spacing: 3) {
        if model.showsPageTitle {
          if let original = renaming, original.id == model.openEntry?.id {
            RecordingNameField(model: model, entry: original, renaming: $renaming)
              .font(.body.weight(.semibold))
          } else {
            HStack(spacing: 6) {
              Text(model.pageTitle)
                .font(.body.weight(.semibold))
                .lineLimit(2)
                .truncationMode(.middle)
                .textSelection(.enabled)
              if let renameAction {
                Button("Rename Recording", systemImage: "pencil") { renameAction() }
                  .labelStyle(.iconOnly)
                  .buttonStyle(.borderless)
                  .help("Change the recording’s name")
                  .accessibilityIdentifier(UITestIdentifiers.renameRecordingButton)
              }
            }
          }
        }
        if showFacet {
          Text(model.selection.title).font(.subheadline).foregroundStyle(.secondary)
        }
      }
    }
  }

  private var renameAction: RecordingNameField.Request? {
    guard model.state == .finished, renaming == nil, let entry = model.openEntry, entry.kind == .recording else {
      return nil
    }
    return RecordingNameField.Request(entry: entry, destination: $renaming)
  }

  /// Everything but a transcript in hand: a recording, progress, a failure,
  /// or a task still on its way.
  @ViewBuilder private var status: some View {
    switch model.state {
    case .idle:
      EmptyView()

    case .recording, .finishingRecording:
      LiveRecordingView(model: model)

    case .transcribing(let id):
      if case .running(let run) = model.jobs[id] {
        VStack(alignment: .leading, spacing: 8) {
          TranscriptionProgress(run: run)
          // Back is navigation, not Cancel: say so, or leaving looks like losing it.
          Text("You can return to the Library while Blurt transcribes.")
            .font(.callout)
            .foregroundStyle(.secondary)
            .fixedSize(horizontal: false, vertical: true)
        }
      }

    case .finished:
      facetContent

    case let .failed(_, message, retry):
      if let retry {
        Label(
          "Couldn’t transcribe this \(LibraryKind(retry).name.lowercased()).", systemImage: "exclamationmark.triangle"
        )
        .font(.headline)
        RetryTranscription(entry: retry, recovery: message, model: model)
      } else {
        Label(message, systemImage: "exclamationmark.triangle")
          .foregroundStyle(.primary)
          .fixedSize(horizontal: false, vertical: true)
      }
      Spacer()
    }
  }

  /// Once there's a transcript, its view and actions — the system's back
  /// button leads (`ReadyView`'s `NavigationStack`): the View
  /// menu, Play or Listen, Copy, and Show in Finder where
  /// there's a file, then Delete in a group of its own.
  @ToolbarContentBuilder private var toolbarItems: some ToolbarContent {
    if model.state == .finished { actions }
  }

  @ToolbarContentBuilder private var actions: some ToolbarContent {
    // Once per build: file-system work, a bookmark's resolution included.
    let audioURL = model.openEntry?.audioURL
    let audioPresent = audioURL.map { FileManager.default.fileExists(atPath: $0.path) } ?? false
    ToolbarItem {
      TranscriptFacetMenu(model: model)
    }
    .transcriptPriority(isCopy: false)
    if model.canPlayShown {
      ToolbarItem { playButton(audioPresent: audioPresent) }
    }
    ToolbarItem { copyButton }
      .transcriptPriority(isCopy: true)
    if let audioURL {
      ToolbarItem {
        Button {
          NSWorkspace.shared.activateFileViewerSelecting([audioURL])
        } label: {
          Label("Show in Finder", systemImage: "folder")
        }
        .disabled(!audioPresent)
        .help("Show the audio or video file in Finder")
      }
      .transcriptPriority(isCopy: false)
    }
    // Delete in a group of its own, apart from the actions that keep the item.
    if let entry = model.openEntry {
      ToolbarSpacer(.fixed)
      ToolbarItem {
        Button {
          pendingDelete = entry
        } label: {
          Label("Delete", systemImage: "trash")
        }
        .help("Delete this item from the Library")
      }
      .transcriptPriority(isCopy: false)
    }
  }

  /// Copies what's showing. Over a view made from the transcript — meeting
  /// notes, a summary — it's a split button: a click copies that view, and
  /// its menu copies the transcript itself, so the words behind the notes
  /// are a click away without going back to Full.
  @ViewBuilder private var copyButton: some View {
    let label = Label(copied ? "Copied" : "Copy", systemImage: copied ? "checkmark" : "doc.on.doc")
    let help = "Copy \(readingName)"
    if model.selection == .full || transcriptText == nil {
      Button {
        model.selectedText.map(copy)
      } label: {
        label
      }
      .disabled(model.selectedText == nil)
      .help(help)
    } else {
      Menu {
        Button("Copy \(model.selection.title)") { model.selectedText.map(copy) }
          .disabled(model.selectedText == nil)
        Button("Copy Transcript") { transcriptText.map(copy) }
      } label: {
        label
      } primaryAction: {
        // While the view is still on its way there's nothing of its own to
        // copy: the click takes the transcript rather than doing nothing.
        (model.selectedText ?? transcriptText).map(copy)
      }
      .help("\(help) or choose Copy Transcript from the menu")
    }
  }

  /// The transcript itself, labelled as Full shows it, whatever view is open.
  private var transcriptText: String? {
    guard case .ready(let text) = model.contents[.full] else {
      return nil
    }
    return text
  }

  /// Name the transcript or selected view in the Copy and Read Aloud tooltips.
  private var readingName: String {
    model.selection == .full ? "the transcript" : "the \(model.selection.title.lowercased())"
  }

  /// The selected facet's text area: the text, or its progress, or why it
  /// failed with a way to try again.
  @ViewBuilder private var facetContent: some View {
    let content = model.contents[model.selection]
    Group {
      switch content {
      case .ready(let text):
        // Inside the page's own scroll (`body`). A transcript's Full tab,
        // with speakers told apart, shows as coloured turns (parsed once,
        // `fullTurns`); everything else is prose, shown as it is.
        Group {
          if model.selection == .full, !model.fullTurns.isEmpty {
            SpeakerTurnsView(turns: model.fullTurns)
          } else {
            TranscriptText(text: text, facet: model.selection)
          }
        }
        .frame(maxWidth: .infinity, alignment: .leading)

      case .failed(let message):
        VStack(alignment: .leading, spacing: 8) {
          Label(model.selection.failureTitle, systemImage: "exclamationmark.triangle").font(.headline)
          Text(message).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
          Button("Try Again") { model.retry() }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)

      case .loading:
        ProgressLine(model.selection.progressTitle)

      case nil:
        // Custom before a request: the popover is asking for one.
        Text("Choose Custom Request from the View menu to get started.")
          .foregroundStyle(.secondary)
      }
    }
    // In the page's scroll a transcript takes its own height; anything else
    // fills what's left of the window.
    .frame(maxHeight: model.selectedText == nil ? .infinity : nil, alignment: .topLeading)
  }

  /// Plays what's showing — the entry's own audio on Full, anything else read
  /// aloud in the user's voice, speech made on the spot — behind one Play and
  /// Stop for both, with a spinner until spoken words start. The tooltip says
  /// which it is. Toolbar-sized, as its neighbours are.
  @ViewBuilder
  private func playButton(audioPresent: Bool) -> some View {
    let original = model.showsOriginalAudio
    let playing = model.isPlayingShown
    let paused = original && model.openEntry.map(model.isPaused) == true
    let play = paused ? "Resume" : "Play"
    let missingAudio = original && !audioPresent
    Button {
      model.togglePlayShown()
    } label: {
      Label {
        Text(model.isPreparingShown ? "Preparing…" : playing ? "Stop" : original ? play : "Read Aloud")
      } icon: {
        Group {
          if model.isPreparingShown {
            ProgressView().controlSize(.small)
          } else {
            Image(systemName: playing ? "stop.circle" : original ? "play.circle" : "speaker.wave.2")
          }
        }
        .frame(width: Self.playIconSize, height: Self.playIconSize)
      }
    }
    .disabled(missingAudio)
    .help(
      missingAudio
        ? "The original audio file is no longer available"
        : playing ? "Stop playback" : original ? "\(play) the original audio" : "Read \(readingName) aloud"
    )
  }

  private func copy(_ transcript: String) {
    NSPasteboard.copyAnnounced(transcript)
    copied = true
  }
}

extension View {
  /// The page's read-only text area: the rest of its height, the text right
  /// on the window under the title, as a Journal entry's is — no box or edge.
  func textAreaSurface() -> some View {
    frame(maxHeight: .infinity)
  }
}
