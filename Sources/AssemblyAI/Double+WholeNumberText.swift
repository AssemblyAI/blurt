import Foundation

extension Double {
  /// `self` rounded to a whole number for a log line (`%.0f`): `1234.5` reads
  /// `"1234"`, `-0.4` reads `"-0"`.
  var wholeNumberText: String {
    #if canImport(Darwin)
      // Apple's `String(format:)` takes C varargs, so strict memory safety
      // flags it; swift-corelibs-foundation's doesn't, and there an `unsafe`
      // marker would itself be a warning (#569).
      unsafe String(format: "%.0f", self)
    #else
      String(format: "%.0f", self)
    #endif
  }
}
