import BlurtEngine
import SwiftUI

struct OverlayView: View {
  /// Horizontal inset of a notice written out on the pill. Internal so
  /// `OverlayWindowController.pillWidth(for:)` sizes the pill with the same value.
  static let errorTextInset: CGFloat = 14

  /// The pill's inner inset and the gap between the orb and what follows it.
  private static let contentInset: CGFloat = 12
  private static let contentSpacing: CGFloat = 8

  // The single source of pill state. The live mic level is *not* read in this
  // body: that would rebuild the whole pill (capsule, shadow, orb) on every
  // ~20 Hz meter tick. Only `bridge.state` is read here (via `state` below); the
  // leaf bar view (`WaveformBarsLevel`, under `WaveformMeter`) reads `bridge.level`,
  // so @Observable confines the per-tick invalidation to the bars — the rest of
  // the pill stays stable.
  let bridge: OverlayBridge

  private var state: OverlayUIState { bridge.state }

  @Environment(\.accessibilityReduceMotion)
  private var reduceMotion

  // The pill is only on screen while a dictation is happening. The panel is
  // always the full pill size (the window is sized off it plus the shadow
  // margin); the *drawn* capsule inside it is what morphs — a circle for the
  // connecting beat, growing out to the full capsule once the mic is live. See
  // `capsuleWidth` and the `.background`/`.mask` below.
  private var pillSize: CGSize { OverlayWindowController.pillSize }

  // The pill body is a solid, opaque capsule — not Liquid Glass. `.regular` glass
  // is an adaptive material that samples the backdrop to decide its light/dark
  // rendering, and can't do so until it's composited on screen; fading in from
  // alpha 0 it flashed white for a frame over a dark desktop before settling.
  // A fixed fill never adapts, so it fades in the same brand ink on any backdrop.
  // Every state shares that one body, `.error` included: the design moves the
  // alarm off the capsule and into the word, which is orange rather than the
  // green the other states use (see `errorPill`).
  private let fillColor = BlurtBrand.ink

  // MARK: - Morph geometry

  /// The connecting beat (and the parked `.idle` the pill rests at between
  /// dictations) is drawn as just the orb in a circle; every other state is the
  /// full-width pill. Keeping this a view-only projection of the state — never
  /// `bridge.pillWidth` — is deliberate: a real width change routes through
  /// `OverlayWindowController.resizePanel`, which resizes the *window* under a
  /// panel-wide fade and would read as a blink, not a morph.
  private var isCircle: Bool {
    switch state {
    // The connecting beat and the parked idle at one end; the success checkmark
    // (Pasted/Done) at the other — the pill grows out of a circle and collapses
    // back into one, a bookend around the expanded waveform.
    case .idle, .connecting, .pasted, .done:
      true

    default:
      false
    }
  }

  /// States that carry the brand orb (hoisted out of the content switch so it
  /// glides between the circle and the pill rather than cross-fading as two orbs).
  private var showsOrb: Bool {
    switch state {
    case .idle, .connecting, .recording, .speaking, .processing, .rewriting, .composing, .commanding:
      true

    case .error, .pasted, .noTarget, .done, .noted:
      false
    }
  }

  /// The success ending (text landed where you were typing): the pill collapses
  /// to the circle with a checkmark. Copied (clipboard) and Noted stay explicit
  /// words — Copied in particular must not read as "pasted into your field".
  private var showsCheck: Bool {
    switch state {
    case .pasted, .done:
      true

    default:
      false
    }
  }

  /// The connecting-only look (dimmed disc + spinning loader arc). Tied to the
  /// real `.connecting` phase, not to `isCircle`: a built-in mic skips connecting,
  /// so its circle shouldn't flash the loader — it just expands.
  private var isConnecting: Bool {
    if case .connecting = state {
      return true
    }
    return false
  }

  /// The transient notices shown as a centered word (no orb, full width): Copied,
  /// Noted, and the Error flash. Pasted/Done are *not* here — they collapse to the
  /// checkmark circle via `showsCheck`.
  private var showsCenteredWord: Bool {
    switch state {
    case .noTarget, .noted, .error:
      true

    default:
      false
    }
  }

  /// The drawn capsule's width: a circle (height × height) for the connecting
  /// beat, else the full pill width the controller set.
  private var capsuleWidth: CGFloat { isCircle ? pillSize.height : bridge.pillWidth }

  private var orbDiameter: CGFloat { BrandOrb.diameter }
  /// The orb's center x at the pill's left anchor (where it rests once expanded).
  private var orbLeadingCenterX: CGFloat { Self.contentInset + orbDiameter / 2 }
  /// How far to shift the orb right so it sits dead-center of the full frame while
  /// the pill is a circle — the capsule grows symmetrically from center, so the
  /// orb rides its leading edge back to the left anchor as the waves fill in.
  private var orbCenteredOffset: CGFloat { bridge.pillWidth / 2 - orbLeadingCenterX }
  /// Where trailing content (meter / wave / status word) starts: clear of the orb.
  private var trailingLeadingPad: CGFloat { Self.contentInset + orbDiameter + Self.contentSpacing }

  /// One animation for the whole pill: it morphs the capsule width and the orb's
  /// glide, and cross-fades content, all on a state change. Suppressed under
  /// Reduce Motion and — as before — for a change the controller flags as a panel
  /// resize (`animatesStateChange`), where the panel's own fade stands in.
  private var stateAnimation: Animation? {
    reduceMotion || !bridge.animatesStateChange ? nil : .easeInOut(duration: 0.3)
  }

  var body: some View {
    Group {
      if showsCenteredWord {
        noticeContent
      } else {
        activeContent
      }
    }
    .frame(width: bridge.pillWidth, height: pillSize.height)
    // Solid, opaque capsule rather than Liquid Glass (see `fillColor`), centered
    // in the full frame and sized to `capsuleWidth` so it can shrink to a circle.
    .background(centeredCapsule.fill(fillColor))
    // A hairline white rim on the fill's edge. A single opaque fill can only
    // separate from one end of the brightness range: the drop shadow below
    // carries light backdrops but is invisible on a dark/black one, where the
    // pill would otherwise lose its silhouette. strokeBorder insets by half the
    // line width, so it stays inside the capsule.
    .overlay(centeredCapsule.strokeBorder(Color.white.opacity(0.12), lineWidth: 1))
    // Clip the content (orb/meter) to the drawn capsule so nothing spills past
    // the circle while it's collapsed.
    .mask(centeredCapsule)
    // Flatten into one layer before shadowing so the drop shadow takes the
    // capsule's rounded alpha, not the rectangular layer bounds. The soft falloff
    // spreads to ~2x the radius plus the offset; OverlayWindowController.shadowMargin
    // is sized to contain that so it fades fully to nothing before the panel edge.
    .compositingGroup()
    .shadow(color: .black.opacity(0.25), radius: 10, y: 3)
    // Drives the circle→pill morph (width, orb glide) and the content cross-fades.
    .animation(stateAnimation, value: state)
    .contentShape(Rectangle())
    // Transparent margin so the shadow has room to render without being clipped
    // by the panel's contentRect. Matches OverlayWindowController.shadowMargin.
    .padding(OverlayWindowController.shadowMargin)
    .accessibilityElement(children: .ignore)
    .accessibilityLabel(state.accessibilityLabel)
    .accessibilityIdentifier(UITestIdentifiers.overlayPill)
  }

  /// A `capsuleWidth`-wide capsule centered in the full frame, for the body fill,
  /// the rim, and the content mask — the one shape the morph animates.
  private var centeredCapsule: some InsettableShape {
    CenteredCapsule(width: capsuleWidth)
  }

  // MARK: - Active content (orb + what rides beside it)

  /// The orb-bearing states. The orb is drawn once, on top, gliding from the
  /// circle's center to the pill's left anchor; the trailing content (meter, the
  /// processing wave, or a status word) fades in as the pill expands.
  private var activeContent: some View {
    ZStack(alignment: .leading) {
      trailingContent
        .padding(.leading, trailingLeadingPad)
        .padding(.trailing, Self.contentInset)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .leading)
        // Hidden while the pill is a circle so only the orb shows; fades in with
        // the expansion.
        .opacity(isCircle ? 0 : 1)

      if showsOrb {
        BrandOrb(animated: !reduceMotion, connecting: isConnecting)
          .padding(.leading, Self.contentInset)
          .offset(x: isCircle ? orbCenteredOffset : 0)
          .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .leading)
      }

      if showsCheck {
        // The success bookend: a green check centered in the collapsed circle.
        SuccessCheck(animated: !reduceMotion)
          .frame(maxWidth: .infinity, maxHeight: .infinity)
      }
    }
  }

  /// What rides to the right of the orb in each active state.
  @ViewBuilder private var trailingContent: some View {
    switch state {
    case .recording, .speaking:
      // The live mic meter — the "speak now" cue — in brand green. A read wears
      // the same pill, the meter following the voice instead of the mic.
      WaveformMeter(bridge: bridge, animated: !reduceMotion, color: BlurtBrand.greenOnDark)

    case .processing:
      // Transcribing / pasting: an autonomous wave in a neutral tone, decoupled
      // from the mic level so it reads as "working" rather than "still listening"
      // (see `ProcessingWave`).
      ProcessingWave(animated: !reduceMotion)

    case .rewriting:
      StatusLineText("Rewriting")

    case .composing:
      StatusLineText("Writing")

    case .commanding:
      StatusLineText("Working")

    case .idle, .connecting, .error, .pasted, .noTarget, .done, .noted:
      // Connecting / idle show only the orb (the circle); notices never reach here.
      Color.clear
    }
  }

  // MARK: - Notices (no orb, centered text — unchanged behaviour)

  @ViewBuilder private var noticeContent: some View {
    switch state {
    case .error(let message, nil):
      // "Error" in the design's orange; the full reason is too long for the pill,
      // so it stays on hover and in the VoiceOver announcement.
      errorPill(help: message)

    case .error(_, let notice?):
      // A failure that spells out its reason (the silent mic: the device name is
      // the diagnosis), on the pill the controller widened to fit, in the same
      // orange. Two runs so a long device name is cut in its middle while the
      // part that says what's wrong always shows in full.
      HStack(spacing: 0) {
        StatusLineText(
          notice.subject + " ",
          color: BlurtBrand.errorOrange,
          truncation: .middle,
          shrinksToFit: false
        )
        StatusLineText(notice.predicate, color: BlurtBrand.errorOrange, shrinksToFit: false)
          .fixedSize()
          .layoutPriority(1)
      }
      .padding(.horizontal, Self.errorTextInset)
      .frame(maxWidth: .infinity, maxHeight: .infinity)
      .transition(.opacity)
      .help(state.accessibilityLabel)

    case .noTarget:
      // Nothing editable was focused, so the transcript went to the clipboard —
      // kept an explicit word (not the success check) precisely so it never reads
      // as "pasted where you were typing".
      centeredNotice("Copied")

    case .noted:
      // A complaint about the last command, logged against it.
      centeredNotice("Noted")

    case .idle, .connecting, .recording, .speaking, .processing, .rewriting, .composing, .commanding,
      .pasted, .done:
      // Orb / checkmark-circle states never reach here (routed to `activeContent`).
      Color.clear
    }
  }

  private func centeredNotice(_ text: String) -> some View {
    StatusLineText(text)
      .frame(maxWidth: .infinity, maxHeight: .infinity)
      .transition(.opacity)
      .help(state.accessibilityLabel)
  }

  /// The transient `.error` notice: the word alone, in the design's orange, on
  /// the same ink body as every other state. The orange *is* the alarm; the
  /// actual failure reason stays on hover (`help`) and in the VoiceOver
  /// announcement, both from `OverlayUIState` so the wording lives in one place.
  private func errorPill(help: String) -> some View {
    StatusLineText("Error", color: BlurtBrand.errorOrange)
      .frame(maxWidth: .infinity, maxHeight: .infinity)
      .transition(.opacity)
      .help(help)
  }
}
