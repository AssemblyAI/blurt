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

  /// Nil when `text`'s text is drawn whole in `tree`, the page's settled
  /// snapshot from before its audit (`ScalingCheck` says why not after);
  /// otherwise what was measured.
  static func clipped(_ text: AuditFinding.Subject, in tree: XCUIElementSnapshot, within screen: CGRect) -> String? {
    guard let (frame, holder) = placed(text, in: tree) else {
      return "[ClipCheck: \(describe(text.frame)) is not in the page's snapshot there]"
    }
    guard screen.contains(frame) else {
      return "[ClipCheck: \(describe(frame)) is not fully on screen]"
    }
    guard let holder else {
      return "[ClipCheck: \(describe(frame)), no element holding it found]"
    }
    let isInside = holder.insetBy(dx: -0.5, dy: -0.5).contains(frame)
    let hasRoom = frame.minX - holder.minX >= room && holder.maxX - frame.maxX >= room
    guard isInside, hasRoom else {
      return "[ClipCheck: \(describe(frame)) in a holder at \(describe(holder)), under \(Int(room)) pt clear each side]"
    }
    return nil
  }

  /// The text the audit named, found in `tree` by its label and size
  /// (`Subject.match`), and the nearest element around it wider than it: the
  /// chip, row or cell it sits in. Only that text: another with the same
  /// label and a different size says nothing about this one.
  private static func placed(
    _ text: AuditFinding.Subject,
    in root: XCUIElementSnapshot
  ) -> (frame: CGRect, holder: CGRect?)? {
    var texts: [XCUIElementSnapshot] = []
    var holders: [ObjectIdentifier: CGRect] = [:]
    var pending: [(node: XCUIElementSnapshot, ancestors: [CGRect])] = [(root, [])]
    while let (node, ancestors) = pending.popLast() {
      if node.elementType == .staticText, node.label == text.label {
        texts.append(node)
        holders[ObjectIdentifier(node)] = ancestors.reversed().first { $0.width > node.frame.width }
      }
      pending += node.children.map { ($0, ancestors + [node.frame]) }
    }
    return text.match(in: texts).map { ($0.frame, holders[ObjectIdentifier($0)]) }
  }

  private static func describe(_ frame: CGRect) -> String {
    "\(Int(frame.width))×\(Int(frame.height)) pt at (\(Int(frame.minX)), \(Int(frame.minY)))"
  }
}
