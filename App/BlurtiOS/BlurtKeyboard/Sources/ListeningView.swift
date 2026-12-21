import BlurtDesign
import BlurtEngine
import BlurtiOSCore
import SwiftUI

/// The timer starts with the first audio frame.
struct ListeningView: View {
  private static let meterRow = MeterBarRow(
    availableSize: CGSize(width: DesignTokens.Metrics.waveformWidth, height: DesignTokens.Metrics.waveformHeight)
  )

  let model: BlurtiOSCore.KeyboardModel
  let scheme: ColorScheme
  @Environment(\.accessibilityReduceMotion)
  private var reduceMotion

  var body: some View {
    let state = model.voiceState
    VStack(spacing: DesignTokens.Metrics.keyGap) {
      Group {
        if state.isRecording {
          recordingMeter(level: min(1, max(0, state.level)))
        } else {
          // A fixed silhouette signals processing without suggesting a live microphone.
          meter(level: 0.6, time: 0, animated: false)
        }
      }
      .foregroundStyle(BlurtTint.signal(scheme))
      .frame(maxWidth: DesignTokens.Metrics.waveformWidth, maxHeight: DesignTokens.Metrics.waveformHeight)
      Text(state.isRecording ? "Listening" : state.activity ?? "")
        .font(.headline)
        .contentTransition(.identity)
      Group {
        if state.isRecording, let start = model.recordingSince {
          Text(start, style: .timer).monospacedDigit()
        } else {
          Text("0:00").hidden()
        }
      }
      .font(.subheadline)
    }
    .minimumScaleFactor(0.6)
    .accessibilityElement(children: .combine)
    .accessibilityAddTraits(.updatesFrequently)
    .multilineTextAlignment(.center)
    .foregroundStyle(BlurtTint.legend(scheme))
    .padding(.horizontal)
  }

  @ViewBuilder
  private func recordingMeter(level: Float) -> some View {
    if reduceMotion {
      meter(level: level, time: 0, animated: false)
    } else {
      TimelineView(.animation(minimumInterval: 1.0 / 30)) { tick in
        meter(level: level, time: tick.date.timeIntervalSinceReferenceDate, animated: true)
          .animation(.linear(duration: 0.08), value: level)  // literal-ok: smooth keyboard meter updates
      }
    }
  }

  private func meter(level: Float, time: TimeInterval, animated: Bool) -> some View {
    let row = Self.meterRow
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
