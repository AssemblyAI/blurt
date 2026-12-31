import BlurtEngine
import SwiftUI

struct OverlayView: View {
  /// The panel measures labels with the same font and margins as the view.
  static let statusFont = NSFont.systemFont(ofSize: 12, weight: .medium)
  static let textInset: CGFloat = 10

  // Only WaveformBarsLevel reads the live level. Meter ticks should never
  // rebuild the rest of the pill or recompute the bar layout.
  let bridge: OverlayBridge

  @Environment(\.accessibilityReduceMotion)
  private var reduceMotion

  private var state: OverlayUIState { bridge.state }
  private var height: CGFloat { OverlayWindowController.pillSize.height }
  private var showsPreview: Bool { state == .recording && !bridge.previewText.isEmpty }

  /// Only the drawn capsule changes shape. Resizing the panel would interrupt
  /// the transition with a fade and change its position on screen.
  private var capsuleWidth: CGFloat {
    switch state {
    case .idle, .connecting, .pasted, .done:
      height

    default:
      bridge.pillWidth
    }
  }

  private var stateAnimation: Animation? {
    reduceMotion || !bridge.animatesStateChange ? nil : .easeInOut(duration: 0.2)
  }

  private var previewAnimation: Animation? {
    reduceMotion ? nil : .easeOut(duration: 0.16)
  }

  var body: some View {
    VStack(spacing: OverlayWindowController.previewSpacing) {
      if showsPreview {
        if reduceMotion {
          previewBubble
        } else {
          previewBubble
            .transition(.opacity.combined(with: .scale(0.96, anchor: .bottom)))
        }
      }
      pill
    }
    .frame(
      width: showsPreview ? max(bridge.pillWidth, OverlayWindowController.previewMaxWidth) : bridge.pillWidth,
      height: height + (showsPreview ? OverlayWindowController.previewSlotHeight : 0),
      alignment: .bottom
    )
    .animation(previewAnimation, value: showsPreview)
    .padding(OverlayWindowController.shadowMargin)
  }

  private var pill: some View {
    ZStack { content }
      .font(Font(Self.statusFont))
      .lineLimit(1)
      .foregroundStyle(.white)
      .frame(width: bridge.pillWidth, height: height)
      // Fixed ink stays consistent over light and dark windows, even during
      // the panel's fade-in. The rim keeps the silhouette on dark desktops.
      .background {
        Capsule().fill(BlurtBrand.ink)
          .frame(width: min(capsuleWidth, bridge.pillWidth))
      }
      .overlay {
        Capsule().strokeBorder(.white.opacity(0.18), lineWidth: 1)
          .frame(width: min(capsuleWidth, bridge.pillWidth))
      }
      .mask {
        Capsule()
          .frame(width: min(capsuleWidth, bridge.pillWidth))
      }
      .compositingGroup()
      .shadow(color: .black.opacity(0.22), radius: 6, y: 2)
      .animation(stateAnimation, value: state)
      .contentShape(Rectangle())
      .accessibilityElement(children: .ignore)
      .accessibilityLabel(state.accessibilityLabel)
      .accessibilityIdentifier(UITestIdentifiers.overlayPill)
  }

  private var previewBubble: some View {
    let shape = RoundedRectangle(cornerRadius: 14, style: .continuous)
    return ViewThatFits(in: .vertical) {
      ForEach([110, 75, 45], id: \.self) { limit in
        Text(verbatim: LivePreviewText.latestWords(bridge.previewText, limit: limit))
          .fixedSize(horizontal: false, vertical: true)
      }
      Text(verbatim: LivePreviewText.latestWords(bridge.previewText, limit: 45))
        .lineLimit(1)
        .truncationMode(.head)
    }
    .font(.system(size: 13, weight: .regular))
    .lineSpacing(2.5)
    .multilineTextAlignment(.center)
    .foregroundStyle(.white.opacity(0.94))
    .padding(.horizontal, 14)
    .padding(.vertical, 8)
    .background(shape.fill(BlurtBrand.ink))
    .overlay(shape.strokeBorder(.white.opacity(0.18), lineWidth: 1))
    .shadow(color: .black.opacity(0.22), radius: 6, y: 2)
    .frame(
      maxWidth: OverlayWindowController.previewMaxWidth,
      maxHeight: OverlayWindowController.previewMaxHeight,
      alignment: .bottom
    )
    .accessibilityElement(children: .combine)
    .accessibilityAddTraits(.updatesFrequently)
    .accessibilityIdentifier(UITestIdentifiers.overlayPreview)
  }

  @ViewBuilder private var content: some View {
    switch state {
    case .idle:
      Color.clear

    case .connecting:
      // The meter is the cue to speak. Keep it hidden until capture is live.
      connectingRing

    case .recording, .speaking:
      HStack(spacing: 6) {
        Image(systemName: state == .recording ? "mic.fill" : "speaker.wave.2.fill")
          .accessibilityHidden(true)
          .font(.system(size: 13, weight: .medium))
          .frame(width: 18)
        WaveformMeter(bridge: bridge, animated: !reduceMotion, color: BlurtBrand.greenOnDark)
      }
      .padding(.leading, 12)
      .padding(.trailing, 10)

    case .processing, .rewriting, .composing, .commanding:
      if bridge.isSlow, let slowText = state.slowPillText {
        HStack(spacing: 6) {
          connectingRing
          Text(slowText)
        }
        .padding(.horizontal, Self.textInset)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
      } else {
        statusLine
      }

    case .pasted, .done:
      Image(systemName: "checkmark")
        .accessibilityHidden(true)
        .font(.system(size: 13, weight: .bold))
        .foregroundStyle(BlurtBrand.greenOnDark)

    case .noTarget, .noted:
      statusLine.help(state.accessibilityLabel)

    case .error:
      statusLine
        .foregroundStyle(BlurtBrand.errorOrange)
        .help(state.accessibilityLabel)
    }
  }

  private var connectingRing: some View {
    TimelineView(.animation(minimumInterval: MicCapture.meterIntervalSeconds, paused: reduceMotion)) { timeline in
      let angle = MeterBarGeometry.rotationDegrees(time: timeline.date.timeIntervalSinceReferenceDate, period: 1)
      Circle()
        .stroke(BlurtBrand.greenOnDark.opacity(0.25), lineWidth: 2)
        .overlay {
          Circle()
            .trim(from: 0, to: 0.33)
            .stroke(BlurtBrand.greenOnDark, style: StrokeStyle(lineWidth: 2, lineCap: .round))
            .rotationEffect(.degrees(reduceMotion ? -90 : angle))
        }
        .frame(width: 12, height: 12)
    }
  }

  private var statusLine: some View {
    Group {
      if let notice = state.pillNotice {
        // Preserve the diagnosis even when a long device or app name must be cut.
        HStack(spacing: 0) {
          Text(notice.subject + " ").truncationMode(.middle)
          Text(notice.predicate).fixedSize().layoutPriority(1)
        }
      } else if let text = state.pillText {
        Text(text)
      }
    }
    .padding(.horizontal, Self.textInset)
    // Hover anywhere on a notice to read the full explanation.
    .frame(maxWidth: .infinity, maxHeight: .infinity)
  }
}
