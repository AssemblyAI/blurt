import XCTest

/// One finding an audit pass raised (`auditPass`).
struct AuditFinding {
  /// Which measurement decides the finding instead of the audit's word.
  enum Check {
    /// "Dynamic Type unsupported" at either size, or "partially unsupported"
    /// at the largest (`isKnownArtifact` drops it at the default size):
    /// `ScalingCheck` compares the text's height at the two sizes.
    case scaling
    /// "Text clipped" on plain text at the largest size: `ClipCheck`
    /// measures the text against what holds it.
    case clip
  }

  /// The element a finding is about, read inside the audit's handler, where
  /// it is the element the audit judged.
  struct Subject {
    /// How far a snapshot's element may sit from where the audit placed it
    /// and still be the one it named.
    private static let tolerance: CGFloat = 2

    let label: String
    let type: XCUIElement.ElementType
    let frame: CGRect

    /// Whether `other` is where the audit placed this element.
    func isAt(_ other: CGRect) -> Bool {
      abs(other.minX - frame.minX) <= Self.tolerance && abs(other.minY - frame.minY) <= Self.tolerance
        && abs(other.width - frame.width) <= Self.tolerance && abs(other.height - frame.height) <= Self.tolerance
    }
  }

  let line: String
  let check: Check?
  let subject: Subject?
}
