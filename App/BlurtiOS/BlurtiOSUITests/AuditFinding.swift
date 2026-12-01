import XCTest

/// One finding an audit pass raised (`auditPass`).
struct AuditFinding {
  /// Which measurement decides the finding instead of the audit's word.
  enum Check {
    /// "Dynamic Type unsupported" or "partially unsupported", at either size:
    /// `ScalingCheck` compares the text's height at the two sizes.
    case scaling
    /// "Text clipped" on plain text at the largest size: `ClipCheck`
    /// measures the text against what holds it.
    case clip
  }

  /// The element a finding is about, read inside the audit's handler, where
  /// it is the element the audit judged.
  struct Subject {
    let label: String
    let type: XCUIElement.ElementType
    let frame: CGRect
  }

  let line: String
  let check: Check?
  let subject: Subject?
}
