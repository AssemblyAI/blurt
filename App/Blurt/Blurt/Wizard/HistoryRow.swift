import AssemblyAI
import BlurtEngine
import SwiftUI

/// One saved entry as a compact two-line row — Journal's entry card, much
/// denser: its kind's glyph, the title (the LLM's for a recording, else the
/// start of the text) over its details and time of day — the day is the
/// section heading — and a ⋯ menu of its actions, as each Journal entry has.
/// A click on the card opens it; the same actions are its contextual menu.
/// A file or recording on its way to a transcript has the system's progress
/// bar in place of its details, as Mail shows a message going out.
struct HistoryRow: View {
  /// Wide enough for the widest kind glyph.
  private static let iconWidth: CGFloat = 20

  let entry: SavedTranscript
  let details: String
  let dayTitle: String
  let actions: EntryActions
  /// The run filling the entry in, if one is: read only for an entry with no
  /// transcript, so other rows don't redraw as it moves (`jobs` is observed).
  let model: TranscriptsModel

  /// The run under way for this entry, if any.
  private var runningPhase: AsyncTranscriptionClient.Phase? {
    guard entry.needsTranscription, case .running(let phase) = model.jobs[entry.id] else {
      return nil
    }
    return phase
  }

  var body: some View {
    let title = entry.title
    let time = entry.date.formatted(date: .omitted, time: .shortened)
    let phase = runningPhase
    HStack(spacing: 8) {
      // Centred on both lines, in a slot of one width, so every title starts
      // at the same x whatever the kind's glyph.
      Image(systemName: LibraryKind(entry).systemImage)
        .foregroundStyle(.secondary)
        .frame(width: Self.iconWidth)
      VStack(alignment: .leading, spacing: 1) {
        Text(title)
          .lineLimit(1)
          .truncationMode(entry.isTranscript ? .middle : .tail)
        detailsLine(phase: phase, time: time)
      }
      Spacer(minLength: 4)
      Menu {
        actions
      } label: {
        Label("Actions", systemImage: "ellipsis")
          .labelStyle(.iconOnly)
      }
      .menuStyle(.borderlessButton)
      .menuIndicator(.hidden)
      .fixedSize()
      .foregroundStyle(.secondary)
      .help("Actions")
      // VoiceOver reaches the same actions on the row itself.
      .accessibilityHidden(true)
    }
    .accessibilityElement(children: .combine)
    .accessibilityLabel("\(title), \(phase.map(Self.spoken) ?? details), \(dayTitle) at \(time)")
    .accessibilityHint(hint(running: phase != nil))
    // The menu's actions, offered to VoiceOver on the row itself.
    .accessibilityActions { actions }
  }

  /// A run's progress as VoiceOver says it: the bar's label is hidden here.
  private static func spoken(_ phase: AsyncTranscriptionClient.Phase) -> String {
    switch phase {
    case .uploading(let fractionSent):
      "Uploading, \(fractionSent.formatted(.percent.precision(.fractionLength(0))))"

    case .transcribing:
      "Transcribing"
    }
  }

  /// Under the title: the details and time, or a run's progress bar.
  @ViewBuilder
  private func detailsLine(phase: AsyncTranscriptionClient.Phase?, time: String) -> some View {
    if let phase {
      TranscriptionProgress(phase: phase)
        .labelsHidden()
        .controlSize(.small)
    } else {
      Text("\(details) · \(time)")
        .font(.subheadline)
        .foregroundStyle(.secondary)
        .monospacedDigit()
        .lineLimit(1)
    }
  }

  private func hint(running: Bool) -> String {
    guard entry.needsTranscription else {
      return "Opens the transcript"
    }
    return running ? "Shows its progress" : "Transcribes it"
  }
}
