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
  /// A subheadline line's height: what a running row's bar stands in for.
  private static let detailsLineHeight: CGFloat = 16

  let entry: SavedTranscript
  let details: String
  let dayTitle: String
  let actions: EntryActions
  /// The run filling the entry in, if one is: read only for an entry with no
  /// transcript, so other rows don't redraw as it moves (`jobs` is observed).
  let model: TranscriptsModel

  /// The run for this entry, if one is under way or ended unseen.
  private var job: TranscriptsModel.Job? {
    entry.needsTranscription ? model.jobs[entry.id] : nil
  }

  /// The details line's words: a run that ended unseen says so, where the
  /// entry would otherwise read "Not transcribed" like one never tried.
  private var shownDetails: String {
    guard case .failed = job else {
      return details
    }
    return "\(LibraryKind(entry).name) · Couldn’t transcribe"
  }

  var body: some View {
    let title = entry.title
    let time = entry.date.formatted(date: .omitted, time: .shortened)
    let currentJob = job
    let phase: AsyncTranscriptionClient.Phase? =
      if case .running(let running) = currentJob { running } else { nil }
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
      // The row's width, not the title's: a running row's bar reaches the ⋯ menu.
      .frame(maxWidth: .infinity, alignment: .leading)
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
    .accessibilityLabel("\(title), \(dayTitle) at \(time)")
    // A value, not part of the label: VoiceOver reads a change in it as a state update.
    .accessibilityValue(phase.map(Self.spoken) ?? shownDetails)
    .accessibilityHint(hint(for: currentJob))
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
        // The details line's height, so the card doesn't shrink while it runs.
        .frame(height: Self.detailsLineHeight)
    } else {
      Text("\(shownDetails) · \(time)")
        .font(.subheadline)
        .foregroundStyle(.secondary)
        .monospacedDigit()
        .lineLimit(1)
    }
  }

  private func hint(for job: TranscriptsModel.Job?) -> String {
    guard entry.needsTranscription else {
      return "Opens the transcript"
    }
    return switch job {
    case .running:
      "Shows its progress"

    case .failed:
      "Shows why it wasn’t transcribed"

    case nil:
      "Transcribes it"
    }
  }
}
