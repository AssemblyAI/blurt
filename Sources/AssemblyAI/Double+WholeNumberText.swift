import Foundation

extension Double {
  private static let wholeNumberFormat = FloatingPointFormatStyle<Double>.number
    .precision(.fractionLength(0))
    .grouping(.never)
    .locale(Locale(identifier: "en_US_POSIX"))

  /// `self` rounded to a whole number for a log line (`%.0f`): `1234.5` reads
  /// `"1234"`, `-0.4` reads `"-0"`.
  var wholeNumberText: String {
    formatted(Self.wholeNumberFormat)
  }
}
