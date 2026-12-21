import BlurtDesign
import BlurtEngine
import BlurtiOSCore
import SwiftUI
import WebKit

/// The recording start comes from the app so returning to the keyboard
/// cannot reset the elapsed time.
struct ListeningView: View {
  // Use the desktop meter's voice envelope and clock-driven sweep. The bar
  // row stays fixed as the host publishes microphone levels at roughly 12 Hz.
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
            .background {
              if model.snapshot.state == .recording {
                SessionWakeLock().frame(width: 1, height: 1).allowsHitTesting(false).accessibilityHidden(true)
              }
            }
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
        if let notice = model.statusLine {
          Text(notice.text)
        } else if state.isRecording, let start = model.recordingSince {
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
          .animation(.linear(duration: 0.08), value: level)  // literal-ok: one app meter update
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

extension ListeningView {
  /// The app may be recording in the background while the user dictates in
  /// another app. Keep the request with the visible meter. Standalone recording
  /// uses the WebKit page it already has.
  private struct SessionWakeLock: UIViewRepresentable {
    final class Coordinator: NSObject, WKNavigationDelegate {
      func webView(_ webView: WKWebView, didFinish _: WKNavigation?) {
        webView.requestScreenWakeLock()
      }
    }

    static func dismantleUIView(_ page: WKWebView, coordinator _: Coordinator) {
      page.navigationDelegate = nil
      page.evaluateJavaScript("window.allowSleep?.()", completionHandler: nil)
    }

    func makeCoordinator() -> Coordinator { Coordinator() }

    func makeUIView(context: Context) -> WKWebView {
      let page = WKWebView.recordingPage()
      page.navigationDelegate = context.coordinator
      page.loadHTMLString(KeyboardCapturePage.displayOnly, baseURL: URL(string: "https://\(KeyboardCapturePage.host)/"))
      return page
    }

    func updateUIView(_: WKWebView, context _: Context) {
      // Meter updates must not reload the page or request another lock.
    }
  }
}
