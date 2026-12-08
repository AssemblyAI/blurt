import BlurtEngine
import SwiftUI

/// The overlay pill's brand orb: a gradient disc that stands where the "● REC"
/// tag used to, present through every working state so the pill has one fixed
/// anchor while its right-hand side changes (bars → label). It replaces the
/// pulsing dot outright — a second blinking cue beside the meter would be noise.
///
/// A hairline ring **rotates** around the disc the whole time the orb is on
/// screen in the live/working states (recording, transcribing). The orb is one
/// object, so it behaves like one — a ring that stopped during recording and
/// restarted on the hand-off to transcribing would read as two different orbs
/// trading places, which is exactly what keeping the disc fixed is meant to
/// avoid. It spins rather than breathes because a pulse says "alive" (speak now)
/// while a sweep says "working, and still going". The disc underneath never moves.
///
/// `connecting` is the one state that looks different: the mic isn't live yet, so
/// a full steady ring (which reads as "ready") would invite the user to talk too
/// early. There the disc dims and the ring becomes a short **indeterminate arc**
/// that spins — a plain "loading" signal — then resolves into the full ring as
/// the pill expands into the live waveform.
struct BrandOrb: View {
  /// Sized off the pill's height rather than stated absolutely, so the orb keeps
  /// the design's disc-to-pill ratio (24 pt in a 40 pt capsule) if the pill is
  /// ever resized. The ring is drawn *inside* the disc's bounds
  /// (`strokeBorder`), so this is the outer diameter of both.
  static let diameter = OverlayWindowController.pillSize.height * (24.0 / 40.0)

  /// Whether to run the rotation (off under Reduce Motion, where the ring/arc is
  /// still drawn — it's part of the mark, not decoration — but holds still).
  let animated: Bool

  /// The "mic isn't live yet" look: dimmed disc and a spinning loader arc instead
  /// of the full ready-state ring. See the type doc for why connecting must not
  /// read as ready.
  var connecting = false

  /// One turn every 1.6 s for the ready-state ring: slow enough to read as
  /// deliberate rather than a spinner thrashing, quick enough that a sub-second
  /// wait still visibly moves.
  private let ringPeriod: Double = 1.6
  /// The connecting arc spins faster — a loader cadence, not the ready ring's
  /// calm sweep — so "working on it" reads before the pill even expands.
  private let arcPeriod: Double = 0.9
  /// How much of the circle the connecting arc covers (a quarter-ish), so it
  /// reads as an indeterminate loader rather than a full ring.
  private let arcTrim: CGFloat = 0.28

  var body: some View {
    Circle()
      .fill(BlurtBrand.orbGradient)
      // Dim the disc while connecting so the orb reads as "not live yet", full
      // strength once the mic is up.
      .opacity(connecting ? 0.5 : 1)
      .frame(width: Self.diameter, height: Self.diameter)
      .overlay { ring }
      // The orb is brand furniture; the pill as a whole already carries the
      // state's accessibility label (see `OverlayView`).
      .accessibilityHidden(true)
  }

  @ViewBuilder private var ring: some View {
    if connecting {
      spin(period: arcPeriod) { loaderArc }
    } else {
      spin(period: ringPeriod) { readyRing }
    }
  }

  /// The ready-state ring. `strokeBorder`, not `stroke`: it insets by half the
  /// line width, so the ring sits flush inside the disc instead of straddling its
  /// edge and fringing the gradient by half a point on every side.
  private var readyRing: some View {
    Circle().strokeBorder(BlurtBrand.orbRingGradient, lineWidth: 1)
  }

  /// The connecting loader: a short bright arc. Inset by half its line width (via
  /// padding) so the rounded cap stays inside the disc rather than straddling its
  /// edge, matching `readyRing`'s flush fit.
  private var loaderArc: some View {
    Circle()
      .trim(from: 0, to: arcTrim)
      .stroke(Color.white, style: StrokeStyle(lineWidth: 1.5, lineCap: .round))
      .padding(0.75)
  }

  /// Wraps a ring/arc in the continuous-clock rotation shared with the meter and
  /// the breathing label — the angle is a pure function of the wall clock, so it
  /// can't drift or depend on a one-shot `repeatForever` a state change restarts
  /// mid-turn. Held still (but still drawn) under Reduce Motion.
  @ViewBuilder
  private func spin<Content: View>(
    period: Double, @ViewBuilder _ content: @escaping () -> Content
  ) -> some View {
    if animated {
      TimelineView(.animation(minimumInterval: overlayAnimationInterval)) { timeline in
        content()
          .rotationEffect(
            .degrees(
              MeterBarGeometry.rotationDegrees(
                time: timeline.date.timeIntervalSinceReferenceDate, period: period
              )
            )
          )
      }
    } else {
      content()
    }
  }
}
