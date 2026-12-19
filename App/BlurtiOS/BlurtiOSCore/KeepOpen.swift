import Foundation

/// Blurt is on: the app-switcher card. When the user swipes up to the switcher
/// with a listening session on, Blurt's card shows this screen in place of
/// whatever the app was on, so the card says the one thing the user has to
/// know there — keep Blurt in the background, and the keyboard dictates in any
/// app. Its words, pure, so the wording is tested and `KeepOpenView` only lays
/// it out.
package nonisolated enum KeepOpen {
  package static let eyebrow = "Dictation Session Active"
  package static let headline = "Keep Blurt open in the background."

  /// The line under the headline: leave it here, and for how long the mic
  /// stays open after the last word (`SharedStore.windowMinutes`, 0 for
  /// until the user stops it), in the words Settings uses for the same choice.
  package static func body(windowMinutes minutes: Int, locale: Locale = .autoupdatingCurrent) -> String {
    guard minutes > 0 else {
      return "To end the session, turn off Dictation Session in Blurt."
    }
    return "Your session ends after \(duration(minutes: minutes, locale: locale)) of inactivity."
  }

  /// A listening window's length as words — "15 minutes", "1 hour" — the one
  /// source for this card and Settings' picker, pluralised by Foundation.
  package static func duration(minutes: Int, locale: Locale = .autoupdatingCurrent) -> String {
    let style = Duration.UnitsFormatStyle(allowedUnits: [.hours, .minutes], width: .wide).locale(locale)
    return Duration.seconds(minutes * 60).formatted(style)
  }
}
