import Foundation

extension URL {
  /// A URL from a literal known to be valid; the SDK's own copy of BlurtEngine's
  /// helper, so neither module reaches into the other.
  init(literal: StaticString) {
    guard let url = URL(string: "\(literal)") else {
      preconditionFailure("Invalid URL literal: \(literal)")
    }
    self = url
  }
}
