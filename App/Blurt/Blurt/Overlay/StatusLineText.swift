import BlurtEngine
import SwiftUI

/// The overlay and its window use the same system type and measurement.
struct StatusLineText: View {
  /// The status-line type, named so `OverlayWindowController.pillWidth(for:)`
  /// measures a written-out notice with exactly what draws it.
  static let fontSize: CGFloat = 11

  let text: String
  /// The text color — brand green for every state but `.error`, which the
  /// design gives its own orange rather than a red pill body.
  var color: Color = BlurtBrand.greenOnDark
  /// Where an over-long line is cut. The tail, except for a device name, which
  /// keeps its distinguishing end ("…Scarlett Solo USB").
  var truncation: Text.TruncationMode = .tail
  var body: some View {
    Text(text)
      .font(.system(size: Self.fontSize, weight: .semibold))
      .lineLimit(1)
      .truncationMode(truncation)
      .foregroundStyle(color)
  }

  init(
    _ text: String,
    color: Color = BlurtBrand.greenOnDark,
    truncation: Text.TruncationMode = .tail
  ) {
    self.text = text
    self.color = color
    self.truncation = truncation
  }
}

/// Redraw cap for the pill's continuous animations — the brand orb's ring sweep
/// (`BrandOrb`, which is why this isn't file-private) and the waveform's idle
/// wave.
///
/// Read from the engine rather than restated: the cap exists *because* of the mic
/// meter's cadence (the level feed and these slow sines can't show anything
/// faster, so rendering at the display's full refresh rate — up to 120 Hz on
/// ProMotion — would only burn energy), so it tracks that one number instead of
/// duplicating it behind a comment that could go stale.
let overlayAnimationInterval = MicCapture.meterIntervalSeconds
