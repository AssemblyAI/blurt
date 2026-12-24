import BlurtDesign
import BlurtEngine
import BlurtiOSCore
import SwiftUI

/// Observe the mic level here so each audio frame redraws only the bars.
struct DictationMeter: View {
  private static let compactHeight = DesignTokens.Metrics.voicebarHeight / 2
  private static let fullRow = MeterBarRow(
    availableSize: CGSize(width: DesignTokens.Metrics.waveformWidth, height: DesignTokens.Metrics.waveformHeight)
  )
  private static let compactRow = MeterBarRow(count: fullRow.count, availableHeight: compactHeight)

  let model: BlurtiOSCore.KeyboardModel
  let scheme: ColorScheme
  let compact: Bool
  @Environment(\.accessibilityReduceMotion)
  private var reduceMotion

  var body: some View {
    Group {
      if model.voiceState.isRecording {
        recordingMeter(level: min(1, max(0, model.recordingLevel)))
      } else {
        // A fixed silhouette signals processing without suggesting a live microphone.
        meter(level: 0.6, time: 0, animated: false)
      }
    }
    .foregroundStyle(BlurtTint.signal(scheme))
    .frame(
      width: DesignTokens.Metrics.waveformWidth,
      height: compact ? nil : DesignTokens.Metrics.waveformHeight
    )
    .frame(
      minHeight: compact ? Self.compactRow.maxBarHeight : nil,
      maxHeight: compact ? Self.compactHeight : nil
    )
  }

  @ViewBuilder
  private func recordingMeter(level: Float) -> some View {
    if reduceMotion {
      meter(level: level, time: 0, animated: false)
    } else {
      TimelineView(.animation(minimumInterval: 1.0 / 30)) { tick in
        meter(level: level, time: tick.date.timeIntervalSinceReferenceDate, animated: true)
      }
    }
  }

  private func meter(level: Float, time: TimeInterval, animated: Bool) -> some View {
    let row = compact ? Self.compactRow : Self.fullRow
    let input = animated ? max(level, 0.2) : level
    return HStack(spacing: MeterBarGeometry.barSpacing) {
      ForEach(0..<row.count, id: \.self) { index in
        Capsule()
          .frame(
            width: MeterBarGeometry.barWidth,
            height: row.height(at: index, level: input, time: time, animated: animated)
          )
      }
    }
    .accessibilityHidden(true)
  }
}
