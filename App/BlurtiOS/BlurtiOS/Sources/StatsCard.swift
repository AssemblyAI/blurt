import BlurtDesign
import BlurtiOSCore
import SwiftUI

/// Lifetime dictations, words, and time saved over typing them, on
/// the Dictate tab. Every dictation counts, from the app or the keyboard; the
/// totals stay on the phone (`DictationStats`).
struct StatsCard: View {
  @AppStorage(DictationStats.defaultsKey)
  private var raw = Data()

  var body: some View {
    let stats = DictationStats.decode(raw)
    let duration = StatFormat.timeSaved(stats.timeSaved())
    if stats.dictations > 0 {
      Section {
        ViewThatFits(in: .horizontal) {
          HStack(alignment: .top, spacing: DesignTokens.Metrics.appLineGap) {
            stat("Dictations", value: StatFormat.count(stats.dictations))
            stat("Words", value: StatFormat.count(stats.words))
            stat("Est. Time Saved", value: duration)
          }
          VStack(alignment: .leading, spacing: DesignTokens.Metrics.appStackGap) {
            stacked("Dictations", value: stats.dictations.formatted())
            stacked("Words", value: stats.words.formatted())
            stacked("Estimated Time Saved", value: duration)
          }
          .monospacedDigit()
        }
        .padding(.vertical, DesignTokens.Metrics.appRowPadY)
      } header: {
        Text("All Time").foregroundStyle(Color.primary)
      }
    }
  }

  private func stacked(_ title: LocalizedStringKey, value: String) -> some View {
    VStack(alignment: .leading) {
      Text(title).font(.footnote).foregroundStyle(BlurtBrand.muted)
      Text(value).font(.body.bold())
    }
    .accessibilityElement(children: .combine)
  }

  private func stat(_ title: LocalizedStringKey, value: String) -> some View {
    VStack(alignment: .leading) {
      Text(value).font(.title2.bold()).monospacedDigit()
      Text(title).font(.footnote).foregroundStyle(BlurtBrand.muted)
    }
    .fixedSize(horizontal: true, vertical: true)
    .frame(maxWidth: .infinity, alignment: .leading)
    .accessibilityElement(children: .combine)
  }
}
