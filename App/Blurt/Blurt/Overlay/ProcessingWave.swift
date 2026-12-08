import BlurtEngine
import SwiftUI

/// The pill's "working" wave for the processing / transcribing state: an
/// autonomous wave travelling across the bar row that is **not** driven by the
/// mic level, drawn in a neutral (non-green) tone.
///
/// A separate leaf from `WaveformBars` precisely so it never reads
/// `bridge.level`: the live green meter is this app's "speak now" cue (shown only
/// while the mic is actually capturing), so the transcribing pill must look
/// clearly different — a different colour and a continuous, level-independent
/// motion — or it would invite the user to keep talking at a mic that is no
/// longer listening. See `WaveformBars` for the recording meter it deliberately
/// contrasts with.
struct ProcessingWave: View {
  // A different cadence and a fuller swing than the recording meter's idle
  // breath (`MeterBarGeometry.breathPeriod`/`breathDepth`), so the two waves
  // don't read as the same motion in two colours.
  private static let period: Double = 1.1
  private static let phaseStep: Double = 0.5
  private static let minFraction: CGFloat = 0.18
  private static let maxFraction: CGFloat = 0.6

  /// Off under Reduce Motion, where the row holds at a steady mid height.
  let animated: Bool
  /// Neutral by default so it never reads as the green "speak now" meter.
  var color = Color.white.opacity(0.55)

  var body: some View {
    // The row count is derived once per layout from the width this view is given
    // (fixed by `OverlayView`, so this `GeometryReader` is a per-layout cost, not
    // a per-tick one — the same reason `WaveformMeter` resolves its row here).
    GeometryReader { geo in
      let count = MeterBarGeometry.barCount(availableWidth: geo.size.width)
      let maxHeight = MeterBarGeometry.maxBarHeight(availableHeight: geo.size.height)
      if animated {
        // Continuous clock so the wave is a pure function of time and can't drift
        // or restart on a state change, capped at the pill's shared redraw rate.
        TimelineView(.animation(minimumInterval: overlayAnimationInterval)) { timeline in
          bars(count: count, maxHeight: maxHeight, time: timeline.date.timeIntervalSinceReferenceDate)
        }
      } else {
        bars(count: count, maxHeight: maxHeight, time: 0)
      }
    }
  }

  private func bars(count: Int, maxHeight: CGFloat, time: TimeInterval) -> some View {
    HStack(spacing: MeterBarGeometry.barSpacing) {
      ForEach(0..<count, id: \.self) { index in
        Capsule()
          .fill(color)
          .frame(
            width: MeterBarGeometry.barWidth,
            height: height(index: index, maxHeight: maxHeight, time: time)
          )
      }
    }
    .frame(maxWidth: .infinity, maxHeight: .infinity)
  }

  /// A travelling raised-sine: each bar trails its left neighbour by `phaseStep`
  /// radians so a crest sweeps left→right, floored and capped so no bar vanishes
  /// or fills the whole height. Under Reduce Motion the row holds at the midpoint.
  private func height(index: Int, maxHeight: CGFloat, time: TimeInterval) -> CGFloat {
    guard animated else {
      return maxHeight * ((Self.minFraction + Self.maxFraction) / 2)
    }
    let phase = time / Self.period * 2 * .pi - Double(index) * Self.phaseStep
    let osc = (sin(phase) + 1) / 2  // 0...1
    let fraction = Self.minFraction + (Self.maxFraction - Self.minFraction) * CGFloat(osc)
    return maxHeight * fraction
  }
}
