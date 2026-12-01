import XCTest

/// The largest-size audit's "text clipped" findings on plain text, checked
/// against what is on screen rather than taken on the audit's word.
///
/// The audit says text "may be clipped at larger Dynamic Type sizes" even at
/// AX XXXL, the largest there is, and it said it of the style editor's
/// "Professional" chip while the chip drew the word whole (#465's run
/// 46111753809: 226 pt of text on a full-width chip). The text is set in a
/// fixed-size face scaled by the app (`ScaledFont`), not a system text style,
/// so the audit can't see that it scales, and one long word has nowhere to
/// wrap. So the claim is checked against the one thing it is about: text
/// drawn whole sits fully on screen, inside the element that holds it, with
/// room left beside it, since text that needed more width would have taken
/// all its holder offers. Anything else fails, and the failure says what was
/// measured.
@MainActor
enum ClipCheck {
  /// How much narrower than its holder the text must be, on each side.
  private static let room: CGFloat = 8

  /// Nil when `text`'s text is drawn whole in `tree`, the page's snapshot
  /// from before its audit (`ScalingCheck` says why not after); otherwise
  /// what was measured.
  static func clipped(_ text: AuditFinding.Subject, in tree: XCUIElementSnapshot, within screen: CGRect) -> String? {
    guard let (frame, holder) = placed(text, in: tree) else {
      return "[ClipCheck: \(describe(text.frame)), not in the page's snapshot or no element holding it]"
    }
    guard screen.contains(frame) else {
      return "[ClipCheck: \(describe(frame)) is not fully on screen]"
    }
    let isInside = holder.insetBy(dx: -0.5, dy: -0.5).contains(frame)
    let hasRoom = frame.minX - holder.minX >= room && holder.maxX - frame.maxX >= room
    guard isInside, hasRoom else {
      return "[ClipCheck: \(describe(frame)) in a holder at \(describe(holder)), under \(Int(room)) pt clear each side]"
    }
    return nil
  }

  /// Where `text` is in `tree`, and the nearest element around it that is
  /// wider than it: the chip, row or cell it sits in. Of several texts with
  /// its label, the one nearest where the audit placed it.
  private static func placed(
    _ text: AuditFinding.Subject,
    in root: XCUIElementSnapshot
  ) -> (frame: CGRect, holder: CGRect)? {
    var found: [(frame: CGRect, holder: CGRect)] = []
    var pending: [(node: XCUIElementSnapshot, ancestors: [CGRect])] = [(root, [])]
    while let (node, ancestors) = pending.popLast() {
      pending += node.children.map { ($0, ancestors + [node.frame]) }
      guard node.elementType == .staticText, node.label == text.label,
        let holder = ancestors.reversed().first(where: { $0.width > node.frame.width })
      else {
        continue
      }
      found.append((node.frame, holder))
    }
    return found.min { distance($0.frame, text.frame) < distance($1.frame, text.frame) }
  }

  private static func distance(_ one: CGRect, _ other: CGRect) -> CGFloat {
    hypot(one.minX - other.minX, one.minY - other.minY)
  }

  private static func describe(_ frame: CGRect) -> String {
    "\(Int(frame.width))×\(Int(frame.height)) pt at (\(Int(frame.minX)), \(Int(frame.minY)))"
  }
}
