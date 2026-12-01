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
    /// How far a snapshot's element may differ in size from the one the audit
    /// named and still be it.
    private static let tolerance: CGFloat = 2

    let label: String
    let type: XCUIElement.ElementType
    let frame: CGRect

    /// Of `candidates` — snapshot elements with this label and type — the one
    /// the audit named: the same size, and of those the nearest where the audit
    /// placed it. Matched by size, not place: the page can move between the
    /// snapshot taken before the pass and the frame the audit reports (CI put
    /// Settings' last rows 240 pt from where the snapshot had them, run
    /// 46559926171), and moving changes where an element is, never its size.
    @MainActor
    func match(in candidates: [XCUIElementSnapshot]) -> XCUIElementSnapshot? {
      candidates
        .filter { node in
          abs(node.frame.width - frame.width) <= Self.tolerance
            && abs(node.frame.height - frame.height) <= Self.tolerance
        }
        .min { distance(to: $0.frame) < distance(to: $1.frame) }
    }

    private func distance(to other: CGRect) -> CGFloat {
      hypot(other.minX - frame.minX, other.minY - frame.minY)
    }
  }

  let line: String
  let check: Check?
  let subject: Subject?
}
