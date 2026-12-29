import BlurtDesign
import BlurtiOSCore
import SwiftUI

/// One tap target for starting and finishing dictation. Extends its hit area
/// to the trailing, top, and bottom margins without displacing the toolbar or
/// suggestions, matching or exceeding `KeyboardMenuButton`'s target footprint.
struct MicKey: View {
  private static let maxTapDuration: Duration = .milliseconds(500)

  let model: BlurtiOSCore.KeyboardModel
  let scheme: ColorScheme
  var besideSuggestions = false
  let onClick: () -> Void
  @Environment(\.accessibilityReduceMotion)
  private var reduceMotion
  @State private var pressed = false
  @State private var pressBeganAt: ContinuousClock.Instant?

  var body: some View {
    let state = model.voiceState
    let disabledFill = BlurtTint.legend(scheme).opacity(DesignTokens.Metrics.opacityDisabled)
    let glyphTint = scheme == .dark ? DesignTokens.Keyboard.appCtaTextDark : DesignTokens.Keyboard.appCtaTextLight
    let diameter = DesignTokens.Metrics.glyphHit
    let trailing = DesignTokens.Metrics.styleChipPad
    let gap = DesignTokens.Metrics.keyGap
    let top = DesignTokens.Metrics.marginVertical
    let slop = KeyboardTouchCoordinator.modifierSlop
    ZStack {
      Image(systemName: state.isRecording ? "checkmark" : "mic.fill")
        .accessibilityHidden(true)
        .font(.system(size: DesignTokens.Typography.sizeGlyph, weight: .semibold))
        .foregroundStyle(glyphTint)
    }
    .frame(width: diameter, height: diameter)
    .background(state.dimmed ? disabledFill : BlurtTint.signal(scheme), in: Circle())
    .brightness(pressed ? DesignTokens.Metrics.opacityPressBrighten : 0)
    .keyboardHighlight(pressed: pressed, reduceMotion: reduceMotion)
    // Only extend inward when the last suggestion slot doesn't use the gap.
    .padding(EdgeInsets(top: top, leading: besideSuggestions ? 0 : gap, bottom: gap, trailing: trailing))
    .keyboardHitArea(BlurtTint.field(scheme))
    .allowsHitTesting(!state.dimmed)
    .accessibilityElement(children: .ignore)
    .accessibilityIdentifier("blurt-mic")
    .accessibilityLabel(state.accessibilityLabel)
    .accessibilityValue(state.activity ?? "")
    .accessibilityAddTraits(.isButton)
    .accessibilityAction { model.tapMic() }
    .accessibilityHidden(state.dimmed)
    .gesture(
      KeyTouchGesture(
        isEnabled: !state.dimmed,
        onChanged: { sample in
          if pressBeganAt == nil { pressBeganAt = .now }
          let withinSlop = abs(sample.translation.width) <= slop && abs(sample.translation.height) <= slop
          let shortPress = pressBeganAt.map { $0.duration(to: .now) < Self.maxTapDuration } ?? false
          pressed = withinSlop && shortPress
        },
        onEnded: { sample in
          let withinSlop = abs(sample.translation.width) <= slop && abs(sample.translation.height) <= slop
          let shortPress = pressBeganAt.map { $0.duration(to: .now) < Self.maxTapDuration } ?? false
          pressed = false
          pressBeganAt = nil
          if withinSlop, shortPress {
            onClick()
            model.tapMic()
          }
        },
        onCancelled: {
          pressed = false
          pressBeganAt = nil
        }
      )
    )
    .onChange(of: state.dimmed) { _, dimmed in
      if dimmed {
        pressed = false
        pressBeganAt = nil
      }
    }
  }
}
