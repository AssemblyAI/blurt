import BlurtDesign
import BlurtEngine
import BlurtiOSCore
import SwiftUI

struct RecentSection: View {
  var coordinator: DictationCoordinator
  @Binding var selected: UUID?
  let limit: Int
  @Binding var rowHeight: CGFloat

  var body: some View {
    Section {
      if coordinator.library.entries.isEmpty {
        VStack {
          BlurtWaveform()
            .frame(width: DesignTokens.Metrics.glyphHit)
            .foregroundStyle(.tint)
          Text("No Recent Dictations").font(.headline)
          Text("Tap the mic on the Blurt keyboard to dictate. Tap the checkmark to finish.")
            .font(.subheadline)
            .foregroundStyle(BlurtBrand.muted)
        }
        .multilineTextAlignment(.center)
        .fixedSize(horizontal: false, vertical: true)
        .frame(maxWidth: .infinity)
        .padding(.vertical, DesignTokens.Metrics.appLineGap)
      }
      ForEach(coordinator.library.entries.prefix(limit)) { entry in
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
    .onGeometryChange(for: CGFloat.self) { proxy in
      proxy.size.height
    } action: { height in
      rowHeight = max(rowHeight, height + 2 * DesignTokens.Metrics.appLineGap)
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
