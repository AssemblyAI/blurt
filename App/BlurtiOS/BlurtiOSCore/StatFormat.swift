import Foundation

/// Compact values for the All Time card.
package nonisolated enum StatFormat {
  /// A count, compact past four digits: `9,999`, then `12K`.
  package static func count(_ value: Int) -> String {
    value < 10_000 ? value.formatted() : value.formatted(.number.notation(.compactName))
  }

  /// Show completed minutes without rounding an estimate up to the next hour.
  package static func timeSaved(_ duration: Duration) -> String {
    guard duration > .zero else {
      return "0 min"
    }
    let minutes = duration.components.seconds / 60
    guard minutes > 0 else {
      return "<1 min"
    }
    let (hours, remainder) = minutes.quotientAndRemainder(dividingBy: 60)
    guard hours > 0 else {
      return "\(minutes.formatted()) min"
    }
    let total = "\(hours.formatted()) hr"
    return remainder == 0 ? total : "\(total) \(remainder.formatted()) min"
  }
}
