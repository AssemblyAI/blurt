import Accessibility
import AppKit
import BlurtEngine
import SwiftUI

/// An opened item, pushed over the main window's Library on its
/// `NavigationStack` as an entry opens in Journal: the system's back button
/// leads the toolbar, the item's actions follow as icons — the View menu,
/// Play, Copy (with Copy Transcript under any other view), Show in Finder, Delete — and its title heads the transcript
/// below. Nothing here is edited, so there's no Done or check mark: back (or
/// Esc) returns to the Library. The same page shows a recording as it runs, a
/// file's progress — which carries on in the Library when back leaves it —
/// and why one failed.
struct TranscriptPage: View {
  /// The play button's icon slot: wide enough for the widest of its glyphs.
  private static let playIconSize: CGFloat = 22
  /// The progress bar's width while a file or recording is on its way: a
  /// bar's length, not the page's, which reads as a divider.
  private static let progressWidth: CGFloat = 320

  var model: TranscriptsModel
  @State private var copied = false
  @State private var pendingDelete: SavedTranscript?

  var body: some View {
    Group {
      if case .finished = model.state, case .ready = model.contents[model.selection] {
        // A transcript scrolls as one page with its title, as a note does:
        // the title goes up with the text rather than staying pinned, and the
        // scroller is the window's own.
        ScrollView {
          VStack(alignment: .leading, spacing: 12) {
            titleLine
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
    // Esc goes back, as the back button does, wherever focus is — a hidden
    // button rather than `onExitCommand`, which needs the page focused and
    // lost it to the View menu. Not over a recording (`dismiss`).
    .background {
      if !model.isRecordingBusy {
        Button("Back") { model.dismiss() }
          .keyboardShortcut(.cancelAction)
          .hidden()
      }
    }
    // The page's replacement is silent otherwise.
    .onChange(of: model.state) { _, state in
      if let announcement = state.announcement { AccessibilityNotification.Announcement(announcement).post() }
    }
    // "Copied" belongs to the text that was copied, not the next view's.
    .onChange(of: model.selection) { copied = false }
    // Asks first; deleting the open entry slides back to the Library.
    .deleteConfirmation(for: $pendingDelete, model: model)
  }

  /// The title heads the page, as Notes' date line heads a note: in the
  /// toolbar it took the actions' room, pushing them into a » menu. Only where
  /// it says something the text doesn't — a recording's or a file's; a
  /// dictation's or a read's would just repeat the words below it.
  @ViewBuilder private var titleLine: some View {
    if model.showsPageTitle {
      Text(model.pageTitle)
        .font(.body.weight(.semibold))
        .lineLimit(2)
        .truncationMode(.middle)
        .textSelection(.enabled)
    }
  }

  /// Everything but a transcript in hand: a recording, progress, a failure,
  /// or a task still on its way.
  @ViewBuilder private var status: some View {
    switch model.state {
    case .idle:
      EmptyView()

    case .recording:
      LiveRecordingView(model: model)

    case .finishingRecording:
      ProgressLine("Finishing…").frame(maxWidth: .infinity, maxHeight: .infinity)

    case .transcribing(let id):
      if case .running(let run) = model.jobs[id] {
        // One block, its label, bar and note on one leading edge, centred in the page.
        VStack(alignment: .leading, spacing: 8) {
          TranscriptionProgress(run: run)
          // Back is navigation, not Cancel: say so, or leaving looks like losing it.
          Text("Transcription continues in the Library if you go back.")
            .font(.callout)
            .foregroundStyle(.secondary)
            .fixedSize(horizontal: false, vertical: true)
        }
        .frame(maxWidth: Self.progressWidth)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
      }

    case .finished:
      facetContent

    case let .failed(_, message, retry):
      Label(message, systemImage: "exclamationmark.triangle")
        .foregroundStyle(.secondary)
        .fixedSize(horizontal: false, vertical: true)
      if let retry { RetryTranscription(entry: retry, model: model) }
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
    ToolbarItem {
      TranscriptFacetMenu(model: model)
    }
    ToolbarItemGroup {
      if model.canPlayShown { playButton }
      copyButton
      if let url = model.openEntry?.audioURL {
        Button {
          NSWorkspace.shared.activateFileViewerSelecting([url])
        } label: {
          Label("Show in Finder", systemImage: "folder")
        }
        .disabled(!FileManager.default.fileExists(atPath: url.path))
        .help("Show in Finder")
      }
    }
    // Delete in a group of its own, apart from the actions that keep the item.
    if let entry = model.openEntry {
      if #available(macOS 26, *) {
        ToolbarSpacer(.fixed)
      }
      ToolbarItem {
        Button {
          pendingDelete = entry
        } label: {
          Label("Delete", systemImage: "trash")
        }
        .help("Delete…")
      }
    }
  }

  /// Copies what's showing. Over a view made from the transcript — meeting
  /// notes, a summary — it's a split button: a click copies that view, and
  /// its menu copies the transcript itself, so the words behind the notes
  /// are a click away without going back to Full.
  @ViewBuilder private var copyButton: some View {
    let label = Label(copied ? "Copied" : "Copy", systemImage: copied ? "checkmark" : "doc.on.doc")
    let help = "Copy \(readingName == "it" ? "the transcript" : readingName)"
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
      .help("\(help); its menu copies the transcript")
    }
  }

  /// The transcript itself, labelled as Full shows it, whatever view is open.
  private var transcriptText: String? {
    guard case .ready(let text) = model.contents[.full] else {
      return nil
    }
    return text
  }

  /// Plays what's showing — the entry's own audio on Full, anything else read
  /// aloud in the user's voice, speech made on the spot — behind one Play and
  /// Stop for both, with a spinner until spoken words start. The tooltip says
  /// which it is. Toolbar-sized, as its neighbours are.
  @ViewBuilder private var playButton: some View {
    let original = model.showsOriginalAudio
    let playing = model.isPlayingShown
    Button {
      model.togglePlayShown()
    } label: {
      Label {
        Text(model.isPreparingShown ? "Preparing…" : playing ? "Stop" : "Play")
      } icon: {
        // One slot for every state, so the toolbar never re-lays itself out
        // as the button changes, and the same play and stop for the entry's
        // audio and for speech, so a press reads as the button changing state.
        Group {
          if model.isPreparingShown {
            ProgressView().controlSize(.small)
          } else {
            Image(systemName: playing ? "stop.circle" : "play.circle")
          }
        }
        .frame(width: Self.playIconSize, height: Self.playIconSize)
      }
    }
    .help(original ? "Play the audio" : "Read \(readingName) aloud")
  }

  /// What Listen reads, mid-sentence: "it" for the transcript, else the view.
  private var readingName: String {
    model.selection == .full ? "it" : model.selection.title.lowercased()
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
            Text(text).textSelection(.enabled)
          }
        }
        .frame(maxWidth: .infinity, alignment: .leading)

      case .failed(let message):
        VStack(spacing: 8) {
          Label(message, systemImage: "exclamationmark.triangle")
            .foregroundStyle(.secondary)
          Button("Try Again") { model.retry() }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .padding()

      case .loading:
        ProgressLine(model.selection.progressTitle).frame(maxWidth: .infinity, maxHeight: .infinity)

      case nil:
        // Custom before a request: the popover is asking for one.
        Text("Describe what to do with the transcript.")
          .foregroundStyle(.secondary)
          .frame(maxWidth: .infinity, maxHeight: .infinity)
      }
    }
    // In the page's scroll a transcript takes its own height; anything else
    // fills what's left of the window.
    .frame(maxHeight: model.selectedText == nil ? .infinity : nil)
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
