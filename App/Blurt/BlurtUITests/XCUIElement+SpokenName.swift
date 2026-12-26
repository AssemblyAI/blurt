import XCTest

extension XCUIElement {
  /// The name VoiceOver reads for a control. macOS 26 gives a toolbar menu's
  /// name as its label, macOS 27 as its title with an empty label.
  var spokenName: String { label.isEmpty ? title : label }
}
