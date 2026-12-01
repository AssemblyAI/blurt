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
  /// The run filling the entry in, if one is (`TranscriptsModel.job(for:)`).
  let model: TranscriptsModel

  var body: some View {
    let title = entry.title
    let time = entry.date.formatted(date: .omitted, time: .shortened)
    let job = model.job(for: entry)
    let run: TranscriptsModel.Run? = if case .running(let running) = job { running } else { nil }
    // A run that ended unseen says so, where the entry would otherwise read
    // "Not transcribed" like one never tried.
    let shownDetails: String = if case .failed = job { LibraryDay.details(of: entry, failed: true) } else { details }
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
        detailsLine(run: run, details: "\(shownDetails) · \(time)")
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
    .accessibilityValue(run.map { Self.spoken($0.phase) } ?? shownDetails)
    .accessibilityHint(hint(for: job))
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

  /// Under the title: the details and time, or a run's progress bar over
  /// them, hidden — the line still sets the card's height, so it doesn't
  /// shrink while the bar shows.
  private func detailsLine(run: TranscriptsModel.Run?, details: String) -> some View {
    Text(details)
      .font(.subheadline)
      .foregroundStyle(.secondary)
      .monospacedDigit()
      .lineLimit(1)
      .opacity(run == nil ? 1 : 0)
      .frame(maxWidth: .infinity, alignment: .leading)
      .overlay {
        if let run {
          TranscriptionProgress(run: run)
            .labelsHidden()
            .controlSize(.small)
            // The row's value says it (`spoken`); the bar's own would be said twice.
            .accessibilityHidden(true)
        }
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
