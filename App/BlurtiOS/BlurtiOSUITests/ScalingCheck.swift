import XCTest

/// The audit's "Dynamic Type unsupported" and "partially unsupported"
/// findings, at either text size, decided by how much the text grew between
/// the two rather than on the audit's word.
///
/// On CI the audit intermittently says it of text that scales: of the rows at
/// the foot of Settings' last page at the default size ("AssemblyAI's privacy
/// policy", "Powered by AssemblyAI", "How fast can you type?"), and of Output
/// styles' "Default" row at AX XXXL, drawn there three times its default
/// height (runs 46535471029 and 46538590775). The same commit passes an hour
/// apart. So each such finding is held, and the test fails on it only if its
/// text is no taller at the largest size than at the default one. A font that
/// doesn't scale stays the same height, and one capped short of AX XXXL grows
/// too little, so either still fails, and the failure says how tall the text
/// was at each size, since the log line is all most readers of a CI failure see.
///
/// Heights come from the snapshot `audit` takes of each page before its audit
/// pass (`measure`), never from a query after it: after
/// `performAccessibilityAudit` returns, XCUI's queries can read the hierarchy
/// as it stood pages earlier, missing the rows that scrolled in last — the
/// very rows above, which is why they were held and never cleared.
@MainActor
struct ScalingCheck {
  private struct Held {
    let finding: String
    let label: String
    let type: XCUIElement.ElementType
  }

  /// How much taller the text must be at AX XXXL. Body text there is about
  /// three times its default size, while a row whose font doesn't scale grows
  /// only by its padding.
  private static let growth: CGFloat = 1.5

  private var held: [Held] = []
  /// The tallest each labelled element was seen fully on screen at the
  /// default size, on any page.
  private var atDefault: [String: CGFloat] = [:]
  /// The same at the largest size.
  private var atLargest: [String: CGFloat] = [:]

  private static func key(_ label: String, _ type: XCUIElement.ElementType) -> String {
    "\(type.rawValue)|\(label)"
  }

  /// Notes how tall every labelled element fully on `screen` is in `tree`,
  /// one page's snapshot at the current text size.
  mutating func measure(_ tree: XCUIElementSnapshot, within screen: CGRect, atDefaultSize: Bool) {
    var pending = [tree]
    while let node = pending.popLast() {
      pending += node.children
      guard screen.contains(node.frame) else {
        continue
      }
      for name in Set([node.label, node.identifier]) where !name.isEmpty {
        let key = Self.key(name, node.elementType)
        let height = node.frame.height
        if atDefaultSize {
          atDefault[key] = max(atDefault[key] ?? 0, height)
        } else {
          atLargest[key] = max(atLargest[key] ?? 0, height)
        }
      }
    }
  }

  /// Holds a Dynamic Type `finding` about the element labelled `label`
  /// instead of failing it.
  mutating func hold(_ finding: String, label: String, type: XCUIElement.ElementType) {
    held.append(Held(finding: finding, label: label, type: type))
  }

  /// The held findings whose text never grew: the ones that fail, each with
  /// what the check measured.
  ///
  /// The text itself is measured when the element the audit named (a link,
  /// a button) exposes it, else that element: every label it carries on
  /// either kind, measured at both sizes.
  func unscaled() -> [String] {
    held.compactMap { item in
      let keys = [Self.key(item.label, .staticText), Self.key(item.label, item.type)]
      let measured = keys.first { atDefault[$0] != nil && atLargest[$0] != nil }
      guard let key = measured, let small = atDefault[key], let large = atLargest[key] else {
        let missing = keys.contains { atDefault[$0] != nil } ? "the largest" : "the default"
        return "\(item.finding) [ScalingCheck: never in full view at \(missing) size]"
      }
      guard large <= small * Self.growth else {
        return nil
      }
      return "\(item.finding) [ScalingCheck: \(Int(small)) pt at the default size, \(Int(large)) pt at the "
        + "largest, under the \(Self.growth)× it needs]"
    }
  }
}
