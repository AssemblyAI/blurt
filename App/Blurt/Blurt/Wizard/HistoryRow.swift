import BlurtEngine
import SwiftUI

/// A two-line entry with its actions in both the trailing and contextual menus.
struct HistoryRow: View {
  /// Wide enough for the widest kind glyph.
  private static let iconWidth: CGFloat = 16

  @Environment(\.backgroundProminence)
  private var prominence
  let entry: SavedTranscript
  let details: String
  let dayTitle: String
  let actions: EntryActions
  @Binding var renaming: SavedTranscript?
  /// The run filling the entry in, if one is (`TranscriptsModel.job(for:)`).
  let model: TranscriptsModel

  var body: some View {
    let title = entry.title
    let time = entry.date.formatted(date: .omitted, time: .shortened)
    let job = model.job(for: entry)
    let run: TranscriptsModel.Run? = if case .running(let running) = job { running } else { nil }
    // A run that ended unseen says so, where the entry would otherwise read
    // "Not transcribed" like one never tried.
    let shownDetails: String =
      if case .failed = job { LibraryDay.details(of: entry, failed: true, kindName: \.name) } else { details }
    HStack(spacing: 6) {
      // Centred on both lines, in a slot of one width, so every title starts
      // at the same x whatever the kind's glyph.
      Image(systemName: LibraryKind(entry).systemImage)
        .foregroundStyle(prominence == .increased ? Color.primary : BlurtBrand.accent)
        .frame(width: Self.iconWidth)
      VStack(alignment: .leading, spacing: 2) {
        if let original = renaming, original.id == entry.id {
          RecordingNameField(model: model, entry: original, renaming: $renaming)
        } else {
          Text(title)
            .lineLimit(1)
            .truncationMode(entry.isTranscript ? .middle : .tail)
        }
        detailsLine(run: run, details: shownDetails)
      }
      // The row's width, not the title's: a running row's bar reaches the ⋯ menu.
      .frame(maxWidth: .infinity, alignment: .leading)
      if run == nil {
        Text(time)
          .font(.subheadline)
          .monospacedDigit()
          .foregroundStyle(.secondary)
          .fixedSize()
      }
      actionMenu
    }
    .accessibilityElement(children: renaming?.id == entry.id ? .contain : .combine)
    .accessibilityLabel("\(title), \(dayTitle) at \(time)")
    // A value, not part of the label: VoiceOver reads a change in it as a state update.
    .accessibilityValue(run.map(\.phase.spokenProgress) ?? shownDetails)
    .accessibilityHint(model.rowHint(for: entry))
    // The menu's actions, offered to VoiceOver on the row itself.
    .accessibilityActions { actions }
  }

  private var actionMenu: some View {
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
    .help("Show actions for this item")
    // VoiceOver reaches the same actions on the row itself.
    .accessibilityHidden(true)
  }

  private func detailsLine(run: TranscriptsModel.Run?, details: String) -> some View {
    HStack {
      Text(run?.progressTitle ?? details)
        .font(.subheadline)
        .foregroundStyle(.secondary)
        .monospacedDigit()
        .lineLimit(1)
      if let run {
        TranscriptionProgress(run: run)
          .labelsHidden()
          .controlSize(.small)
          .accessibilityHidden(true)
      }
    }
  }
}
