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
      maxWidth: DesignTokens.Metrics.waveformWidth,
      maxHeight: compact ? Self.compactHeight : DesignTokens.Metrics.waveformHeight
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
    let tint = BlurtTint.signal(scheme)
    return Canvas { context, size in
      let barWidth = MeterBarGeometry.barWidth
      let spacing = MeterBarGeometry.barSpacing
      let totalWidth = CGFloat(row.count) * barWidth + CGFloat(max(0, row.count - 1)) * spacing
      var x = (size.width - totalWidth) / 2
      let midY = size.height / 2
      let radius = barWidth / 2
      for index in 0..<row.count {
        let height = row.height(at: index, level: input, time: time, animated: animated)
        let origin = CGPoint(x: x, y: midY - height / 2)  // literal-ok: vertical center
        let rect = CGRect(origin: origin, size: CGSize(width: barWidth, height: height))
        context.fill(Path(roundedRect: rect, cornerRadius: radius), with: .color(tint))
        x += barWidth + spacing
      }
    }
    .accessibilityHidden(true)
  }
}
