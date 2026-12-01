import Foundation

extension String {
  /// The string trimmed of surrounding whitespace, or nil when nothing is left.
  func trimmedNonEmpty() -> String? {
    let trimmed = trimmingCharacters(in: .whitespacesAndNewlines)
    return trimmed.isEmpty ? nil : trimmed
  }
}
