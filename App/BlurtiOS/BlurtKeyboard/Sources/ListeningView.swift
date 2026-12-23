import BlurtDesign
import BlurtiOSCore
import SwiftUI

/// The timer starts with the first audio frame.
struct ListeningView: View {
  let model: BlurtiOSCore.KeyboardModel
  let scheme: ColorScheme

  var body: some View {
    if model.recordingPreview.isEmpty {
      meterAndStatus
    } else {
      ViewThatFits(in: .vertical) {
        ForEach([160, 100, 60, 30], id: \.self) { limit in
          Text(verbatim: latestWords(limit))
            .fixedSize(horizontal: false, vertical: true)
        }
        Text(verbatim: latestWords(30)).lineLimit(1).truncationMode(.head)
      }
      .font(.title2)
      .lineSpacing(DesignTokens.Metrics.styleChipGap)
      .foregroundStyle(BlurtTint.legend(scheme))
      .frame(maxWidth: .infinity, alignment: .leading)
      .padding(.horizontal, DesignTokens.Metrics.termPad + DesignTokens.Metrics.keyGap)
      .accessibilityAddTraits(.updatesFrequently)
      .accessibilityIdentifier("blurt-dictation-preview")
    }
  }

  private var meterAndStatus: some View {
    let state = model.voiceState
    return VStack(spacing: DesignTokens.Metrics.keyGap) {
      DictationMeter(model: model, scheme: scheme, compact: false)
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

  // Fit the newest phrase in the available space. Multiline head truncation
  // would keep the opening lines and truncate only the last line.
  private func latestWords(_ limit: Int) -> String {
    let text = model.recordingPreview
    let tail = text.suffix(limit)
    guard tail.startIndex != text.startIndex else {
      return text
    }
    if let stop = tail.prefix(limit / 3).firstIndex(where: { ".!?。！？".contains($0) }) {
      return String(tail[stop...].dropFirst().drop(while: \.isWhitespace))
    }
    let words = tail.drop { !$0.isWhitespace }.drop(while: \.isWhitespace)
    return "…" + (words.isEmpty ? tail : words)
  }
}
