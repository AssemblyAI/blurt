import XCTest

/// The audit's Dynamic Type findings, decided by how much the text grew
/// between the two text sizes rather than on the audit's word.
///
/// On CI the audit intermittently says it of text that scales: "unsupported"
/// of the rows at the foot of Settings' last page at the default size
/// ("AssemblyAI's privacy policy", "Powered by AssemblyAI", "How fast can you
/// type?"), and "partially unsupported" of Output styles' "Default" row at
/// AX XXXL, drawn there three times its default height (runs 46535471029 and
/// 46538590775). The same commit passes an hour apart. So each such finding
/// is held, and the test fails on it unless its text is more than 1.5× as
/// tall at the largest size as at the default one. A font that doesn't scale
/// stays the same height, and one capped short of AX XXXL grows too little,
/// so either still fails, and the failure says how tall the text was at each
/// size, since the log line is all most readers of a CI failure see.
///
/// The element the audit named is measured itself, in its own page; at the
/// other size it can only be found by its label, so it is compared with the
/// least favourable element so labelled — the shortest at the largest size,
/// the tallest at the default — and a twin with the same label that does
/// scale can't clear text that doesn't.
///
/// Every height comes from a page's settled snapshot, taken before its audit
/// pass, never from a query after it: after `performAccessibilityAudit`
/// returns, XCUI's queries can read the hierarchy as it stood pages earlier,
/// missing the rows that scrolled in last — the very rows above, which is
/// why they were held and never cleared.
@MainActor
struct ScalingCheck {
  private struct Held {
    let finding: String
    let label: String
    let isDefaultSize: Bool
    /// The named element's own height in its page, per key it is measured
    /// under: its text when it exposes one, and itself.
    let own: [String: CGFloat]
  }

  /// How much taller the text must be at AX XXXL. Body text there is about
  /// three times its default size, while a row whose font doesn't scale grows
  /// only by its padding.
  private static let growth: CGFloat = 1.5

  private var held: [Held] = []
  /// The tallest each labelled element was seen fully on screen at the
  /// default size, on any page.
  private var tallestAtDefault: [String: CGFloat] = [:]
  /// The shortest each was seen fully on screen at the largest size.
  private var shortestAtLargest: [String: CGFloat] = [:]
  private var auditedDefault = false
  private var auditedLargest = false

  private static func key(_ label: String, _ type: XCUIElement.ElementType) -> String {
    "\(type.rawValue)|\(label)"
  }

  /// Every node of `tree`, depth first.
  private static func nodes(of tree: XCUIElementSnapshot) -> [XCUIElementSnapshot] {
    var all: [XCUIElementSnapshot] = []
    var pending = [tree]
    while let node = pending.popLast() {
      all.append(node)
      pending += node.children
    }
    return all
  }

  /// Notes how tall every labelled element fully on `screen` is in `tree`,
  /// one page's snapshot at the current text size.
  mutating func measure(_ tree: XCUIElementSnapshot, within screen: CGRect, atDefaultSize: Bool) {
    if atDefaultSize {
      auditedDefault = true
    } else {
      auditedLargest = true
    }
    for node in Self.nodes(of: tree) where screen.contains(node.frame) {
      for name in Set([node.label, node.identifier]) where !name.isEmpty {
        let key = Self.key(name, node.elementType)
        let height = node.frame.height
        if atDefaultSize {
          tallestAtDefault[key] = max(tallestAtDefault[key] ?? 0, height)
        } else {
          shortestAtLargest[key] = min(shortestAtLargest[key] ?? .infinity, height)
        }
      }
    }
  }

  /// Holds a Dynamic Type `finding` about `subject` instead of failing it,
  /// with its height in `page`: its own, and that of the text it holds with
  /// the same label, if any (a link, a button).
  mutating func hold(
    _ finding: String,
    about subject: AuditFinding.Subject,
    in page: XCUIElementSnapshot,
    atDefaultSize: Bool
  ) {
    var own: [String: CGFloat] = [:]
    let labelled = Self.nodes(of: page).filter { $0.label == subject.label }
    if let named = subject.match(in: labelled.filter { $0.elementType == subject.type }) {
      own[Self.key(subject.label, subject.type)] = named.frame.height
      let around = named.frame.insetBy(dx: -1, dy: -1)
      if let text = labelled.first(where: { $0.elementType == .staticText && around.contains($0.frame) }) {
        own[Self.key(subject.label, .staticText)] = text.frame.height
      }
    }
    held.append(Held(finding: finding, label: subject.label, isDefaultSize: atDefaultSize, own: own))
  }

  /// The held findings whose text never grew enough: the ones that fail,
  /// each with what the check measured.
  func unscaled() -> [String] {
    held.compactMap { item in
      guard auditedDefault, auditedLargest else {
        let only = auditedDefault ? "default" : "largest"
        return "\(item.finding) [ScalingCheck: not measured; only the \(only) size was audited]"
      }
      // The text itself when the named element exposes it, else the element.
      let text = Self.key(item.label, .staticText)
      for key in [text] + item.own.keys.filter({ $0 != text }) {
        guard let own = item.own[key],
          let other = item.isDefaultSize ? shortestAtLargest[key] : tallestAtDefault[key]
        else {
          continue
        }
        let (small, large) = item.isDefaultSize ? (own, other) : (other, own)
        if large > small * Self.growth {
          return nil
        }
        return "\(item.finding) [ScalingCheck: \(Int(small)) pt at the default size, \(Int(large)) pt at the "
          + "largest, not more than the \(Self.growth)× it needs]"
      }
      let missing =
        item.own.isEmpty
        ? "not in its page's snapshot where the audit placed it"
        : "never in full view at the \(item.isDefaultSize ? "largest" : "default") size"
      return "\(item.finding) [ScalingCheck: \(missing)]"
    }
  }
}
