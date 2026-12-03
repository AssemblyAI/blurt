import Foundation
import XCTest

extension AccessibilityAuditTests {
  /// What every audit pass is timed against, and each launch stamped with.
  static let passClock = ContinuousClock()  // wall-clock-ok: times audits; nothing waits on it

  /// Runs one audit pass (`auditPass`) and prints an `audit pass:` line: how
  /// long it took, how much of that the handler's element queries spent, and
  /// how long after its launch the app was audited. ios-uitest.sh copies these
  /// into the job log beside the warm passes' (`warmAudit`). Every `Code=-56`
  /// on record hit a shard's first test even after the warm-up, and the log
  /// never said why: these lines are what the next one is read from. A pass
  /// that throws is reported and rethrown, never run again.
  static func timed(
    _ name: String,
    launchedAt launch: ContinuousClock.Instant?,
    _ pass: () throws -> (findings: [AuditFinding], inHandler: Duration)
  ) throws -> [AuditFinding] {
    let start = passClock.now
    let since = launch.map { ", \(seconds(start - $0)) after launch" } ?? ""
    do {
      let result = try pass()
      let took = seconds(passClock.now - start)
      print(
        "audit pass: [\(name)] completed with \(result.findings.count) finding(s) in \(took)"
          + " (handler \(seconds(result.inHandler)))\(since)"
      )
      return result.findings
    } catch {
      print("audit pass: [\(name)] did not complete in \(seconds(passClock.now - start))\(since): \(error)")
      throw error
    }
  }

  /// One audit of `app` for `types`: each finding, with the element it is
  /// about and, for a Dynamic Type finding at either size or a largest-size
  /// "text clipped" one on plain text, the measurement that decides it
  /// (`AuditFinding.Check`), and the time the handler spent sorting them. The
  /// findings `isKnownArtifact` explains are left out. A pass XCTest fails to
  /// complete (`Code=-56`, the simulator didn't answer in time) fails the
  /// test: it is not run again.
  static func auditPass(
    of app: XCUIApplication,
    for types: XCUIAccessibilityAuditType,
    atDefaultSize isDefaultSize: Bool,
    bars: [CGRect],
    screen: CGRect
  ) throws -> (findings: [AuditFinding], inHandler: Duration) {
    var raised: [AuditFinding] = []
    var inHandler = Duration.zero
    try app.performAccessibilityAudit(for: types) { issue in
      let entered = passClock.now
      defer { inHandler += passClock.now - entered }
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
    return (raised, inHandler)
  }

  /// A duration as the timing lines print it, to a tenth of its last unit
  /// (the warm passes' format).
  static func seconds(_ duration: Duration) -> String {
    duration.formatted(.units(fractionalPart: .show(length: 1)))
  }
}
