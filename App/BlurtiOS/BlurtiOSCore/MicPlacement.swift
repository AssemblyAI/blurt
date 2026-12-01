import Foundation

/// Where the keyboard's mic goes, the user's choice in onboarding and in
/// Settings (`SharedStore.micPlacement`): in the bottom row beside space,
/// where Apple's own row has a key, or front and centre in the bar above the
/// keys. The keyboard reads it at every appearance.
package nonisolated enum MicPlacement: String, CaseIterable, Identifiable, Sendable {
  /// `123 · space · mic · return`: the mic is one of Apple's keys.
  case row
  /// The mic centred in the bar above the keys; the bottom row is Apple's own.
  case bar

  /// Until the user picks: the row, where the mic has always been.
  package static let fallback = Self.row

  package var id: String { rawValue }

  /// The choice's name, on its tile.
  package var title: String {
    switch self {
    case .row:
      "Bottom row"

    case .bar:
      "Above the keys"
    }
  }

  /// One line under the name: what the choice is for.
  package var detail: String {
    switch self {
    case .row:
      "Beside space, like any other key."

    case .bar:
      "Front and centre, easy to reach."
    }
  }
}
