import Foundation
import XCTest

extension AccessibilityAuditTests {
  /// One audit of `app` for `types`: each finding, with the element it is
  /// about and, for a Dynamic Type finding at either size or a largest-size
  /// "text clipped" one on plain text, the measurement that decides it
  /// (`AuditFinding.Check`). The findings `isKnownArtifact` explains are left
  /// out. A pass XCTest fails to complete (`Code=-56`, the simulator didn't
  /// answer in time) fails the test: it is not run again.
  static func auditPass(
    of app: XCUIApplication,
    for types: XCUIAccessibilityAuditType,
    atDefaultSize isDefaultSize: Bool,
    bars: [CGRect],
    screen: CGRect
  ) throws -> [AuditFinding] {
    var raised: [AuditFinding] = []
    try app.performAccessibilityAudit(for: types) { issue in
      if Self.isKnownArtifact(issue, atDefaultSize: isDefaultSize, bars: bars, screen: screen) {
        return true
      }
      let subject = issue.element.flatMap { element in
        element.exists
          ? AuditFinding.Subject(label: element.label, type: element.elementType, frame: element.frame) : nil
      }
      var check: AuditFinding.Check?
      if issue.auditType == .dynamicType {
        check = .scaling
      } else if issue.auditType == .textClipped, !isDefaultSize, subject?.type == .staticText {
        check = .clip
      }
      raised.append(AuditFinding(line: Self.describe(issue, about: subject), check: check, subject: subject))
      return true
    }
    return raised
  }
}
