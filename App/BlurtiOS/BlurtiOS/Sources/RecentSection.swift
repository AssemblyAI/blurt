import BlurtDesign
import BlurtEngine
import SwiftUI

struct RecentSection: View {
  var coordinator: DictationCoordinator
  @Binding var selected: UUID?

  var body: some View {
    Section {
      if coordinator.library.entries.isEmpty {
        VStack {
          BlurtWaveform()
            .frame(width: DesignTokens.Metrics.glyphHit)
            .foregroundStyle(.tint)
          Text("No Recent Dictations").font(.headline)
          Text("Your last three dictations appear here.")
            .font(.subheadline)
            .foregroundStyle(BlurtBrand.muted)
        }
        .multilineTextAlignment(.center)
        .fixedSize(horizontal: false, vertical: true)
        .frame(maxWidth: .infinity)
        .padding(.vertical, DesignTokens.Metrics.appLineGap)
      }
      ForEach(coordinator.library.entries.prefix(RecentDictations.displayCapacity)) { entry in
        row(entry)
      }
    } header: {
      if !coordinator.library.entries.isEmpty {
        Text("Recent").foregroundStyle(Color.primary)
      }
    }
  }

  private func row(_ entry: SavedTranscript) -> some View {
    HStack(alignment: .top) {
      Button {
        selected = entry.id
      } label: {
        DictationPreview(text: entry.text, metadata: metadata(entry))
      }
      .buttonStyle(.plain)
      .accessibilityHint("Opens the full dictation.")
      CopyDictationButton(entry: entry, identifiesRow: true)
    }
    .listRowInsets(
      EdgeInsets(
        top: DesignTokens.Metrics.appLineGap,
        leading: DesignTokens.Metrics.appPagePad,
        bottom: DesignTokens.Metrics.appLineGap,
        trailing: DesignTokens.Metrics.appFormInset
      )
    )
  }

  private func metadata(_ entry: SavedTranscript) -> Text {
    let time =
      Calendar.current.isDateInToday(entry.date)
      ? Text(entry.date, format: .dateTime.hour().minute())
      : Text(entry.date, format: .dateTime.month().day().hour().minute())
    if let style = entry.style {
      return Text("\(time) · \(style)")
    }
    return time
  }
}
