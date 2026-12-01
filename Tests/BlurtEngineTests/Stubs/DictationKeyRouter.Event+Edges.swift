@testable import BlurtEngine

extension DictationKeyRouter.Event {
  /// `keyCode`'s modifier going down, or coming up.
  static func down(_ keyCode: Int) -> Self { .flagsChanged(keyCode: keyCode, triggerFlagIsOn: true) }
  static func up(_ keyCode: Int) -> Self { .flagsChanged(keyCode: keyCode, triggerFlagIsOn: false) }
}
