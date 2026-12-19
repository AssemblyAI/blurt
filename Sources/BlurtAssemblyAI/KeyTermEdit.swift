import AssemblyAI
import BlurtEngine

/// Preview an entire Settings field (empty existing list), an addition, or a selection
/// from a shared pack. A host can limit the saved count independently of the wire budget.
public struct KeyTermEdit: Sendable {
  // periphery:ignore - the iOS editors use the selection and capacity below.
  public let available: Set<String>
  // periphery:ignore - iOS distinguishes an empty field from a duplicate.
  public let alreadyAdded: Bool
  // periphery:ignore - iOS shows the number selected.
  public let additions: [String]
  // periphery:ignore - iOS caps its saved list.
  public let remaining: Int
  // periphery:ignore - iOS caps its saved list.
  public var overLimit: Bool { additions.count > remaining }
  public let warning: String?

  public init(_ draft: String, existing: [String] = [], excluding: Set<String> = []) {
    let proposals = KeyTermList.parse(draft)
    let fresh = KeyTermList.additions(proposals, to: existing)
    available = Set(fresh)
    alreadyAdded = !proposals.isEmpty && fresh.isEmpty
    additions = fresh.filter { !excluding.contains($0) }
    remaining = max(0, KeyTerms.termCap - existing.count)
    let terms = existing + additions
    let sent = KeyTerms.fitted(terms).count
    warning =
      sent < terms.count
      ? "Blurt can send \(sent) of \(terms.count) terms to AssemblyAI. Shorten long terms or remove some."
      : nil
  }

  // periphery:ignore - the iOS term editor filters its field through this.
  /// The draft after an edit, without the period iOS's double-space shortcut
  /// adds: a term would be saved as "Xiaomi." and never match. The shortcut
  /// turns a trailing space into ". " in one edit; typing "Inc." passes
  /// through "Inc." first, so a period typed by hand is kept.
  public static func undoingPeriodShortcut(from old: String, to new: String) -> String {
    guard old.hasSuffix(" "), new == old.dropLast() + ". " else {
      return new
    }
    return old + " "
  }

  // periphery:ignore - the iOS editors commit against a fresh App Group read.
  public func applying(to current: [String]) -> [String] {
    KeyTermList.appending(KeyTermList.join(additions), to: current, maxCount: KeyTerms.termCap)
  }
}
