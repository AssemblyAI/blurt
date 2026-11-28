import XCTest

/// The default-size audit's "Dynamic Type unsupported" findings, held until
/// the largest text size shows whether the text really doesn't scale.
///
/// On CI, and never on a Mac, that audit intermittently calls the rows at the
/// foot of Settings' last page ("AssemblyAI's privacy policy", "Powered by
/// AssemblyAI", "How fast can you type?") unsupported, while the same rows
/// render visibly larger at AX XXXL in the same test and the same commit
/// passes an hour apart. So the claim is checked against the one thing it is
/// about: a held finding fails only if its text is no taller at the largest
/// size than at the default one, or never comes into full view there. A font
/// that doesn't scale stays the same height and still fails, and the failure
/// says which of the two it was, with the heights, since the log line is all
/// most readers of a CI failure see.
@MainActor
struct ScalingCheck {
  private struct Held {
    let finding: String
    let label: String
    let type: XCUIElement.ElementType
    let height: CGFloat
  }

  /// How much taller the text must be at AX XXXL. Body text there is about
  /// three times its default size, while a row whose font doesn't scale grows
  /// only by its padding.
  private static let growth: CGFloat = 1.5

  private var held: [Held] = []
  /// The tallest each held text was seen at the largest size, on any page.
  private var largest: [String: CGFloat] = [:]

  /// How tall the text labelled `label` is where it is in full view: the text
  /// itself when the audit's element (a link, a button) exposes it, else that
  /// element. Nil when it isn't on screen.
  ///
  /// Every element so labelled is a candidate, not just the first: all three
  /// rows this has held share their label with another element (Home's
  /// "Powered by AssemblyAI", the consent sheet's privacy-policy link) or
  /// with a copy of their own row the list keeps off screen, and a first
  /// match off screen left the one in view unmeasured — "never in full view"
  /// with the row on screen (run 46182989383, where `auditScrolling`'s end
  /// check found it).
  private static func height(
    of label: String,
    type: XCUIElement.ElementType,
    in app: XCUIApplication,
    within screen: CGRect
  ) -> CGFloat? {
    let labelled = NSPredicate(format: "label == %@ OR identifier == %@", label, label)
    let candidates = [app.staticTexts, app.descendants(matching: type)]
      .flatMap { $0.matching(labelled).allElementsBoundByIndex }
    return candidates.first { screen.contains($0.frame) }?.frame.height
  }

  private static func key(_ label: String, _ type: XCUIElement.ElementType) -> String {
    "\(type.rawValue)|\(label)"
  }

  /// Holds a default-size `finding` about `element` instead of failing it.
  mutating func hold(_ finding: String, about element: XCUIElement, in app: XCUIApplication, within screen: CGRect) {
    let label = element.label
    let type = element.elementType
    let height = Self.height(of: label, type: type, in: app, within: screen) ?? element.frame.height
    held.append(Held(finding: finding, label: label, type: type, height: height))
  }

  /// At the largest size: notes how tall each held text is on this page.
  mutating func measure(in app: XCUIApplication, within screen: CGRect) {
    for item in held {
      guard let height = Self.height(of: item.label, type: item.type, in: app, within: screen) else {
        continue
      }
      let key = Self.key(item.label, item.type)
      largest[key] = max(largest[key] ?? 0, height)
    }
  }

  /// The held findings whose text never grew: the ones that fail, each with
  /// what the check measured.
  func unscaled() -> [String] {
    held.compactMap { item in
      let measured = "\(Int(item.height)) pt at the default size"
      guard let tallest = largest[Self.key(item.label, item.type)] else {
        return "\(item.finding) [ScalingCheck: \(measured); never in full view at the largest size]"
      }
      guard tallest <= item.height * Self.growth else {
        return nil
      }
      return "\(item.finding) [ScalingCheck: \(measured), \(Int(tallest)) pt at the largest, "
        + "under the \(Self.growth)× it needs]"
    }
  }
}
