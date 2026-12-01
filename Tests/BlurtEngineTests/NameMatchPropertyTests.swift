import Foundation
import Testing

@testable import BlurtEngine

/// `NameMatch.best` over generated names: whatever the candidates, the pick is
/// one of them and no other candidate matches better. Seeded, so a failure
/// replays exactly.
@Suite("NameMatch properties")
struct NameMatchPropertyTests {
  /// How well a candidate's key matches the query, best first; nil when it doesn't.
  enum Tier: Int, Comparable {
    case exact, prefix, word

    init?(key: String, query: String) {
      if key == query {
        self = .exact
      } else if key.hasPrefix(query) {
        self = .prefix
      } else if key.split(separator: " ").map(String.init).contains(query) {
        self = .word
      } else {
        return nil
      }
    }

    static func < (lhs: Self, rhs: Self) -> Bool { lhs.rawValue < rhs.rawValue }
  }

  static let words = [
    "visual", "studio", "code", "google", "chrome", "export", "as", "pdf", "safari", "notes", "note", "cafe", "café",
    "page", "setup", "x",
  ]
  static let suffixes = ["", "", "", "…", "...", ".app", " "]

  static func name(_ rng: inout Seeded) -> String {
    let count = Int.random(in: 1...3, using: &rng)
    let text = (0..<count).map { _ in words.randomElement(using: &rng) ?? "x" }.joined(separator: " ")
    return recased(text, &rng) + (suffixes.randomElement(using: &rng) ?? "")
  }

  static func recased(_ text: String, _ rng: inout Seeded) -> String {
    switch Int.random(in: 0..<3, using: &rng) {
    case 0:
      text.capitalized

    case 1:
      text.uppercased()

    default:
      text
    }
  }

  /// A query: often the start of a candidate's words, else any name, a blank or a miss.
  static func query(among candidates: [String], _ rng: inout Seeded) -> String {
    switch Int.random(in: 0..<6, using: &rng) {
    case 0, 1:
      guard let candidate = candidates.randomElement(using: &rng) else {
        return "nothing"
      }
      let parts = NameMatch.normalized(candidate).split(separator: " ")
      return recased(parts.prefix(Int.random(in: 1...max(1, parts.count), using: &rng)).joined(separator: " "), &rng)

    case 2:
      return recased(words.randomElement(using: &rng) ?? "x", &rng)

    case 3:
      return ["", " ", "…", ".app"].randomElement(using: &rng) ?? ""

    default:
      return name(&rng)
    }
  }

  @Test("the pick is a candidate, and none matches in a better tier or more briefly in its own")
  func bestIsBest() {
    var rng = Seeded(name: "NameMatch.best")
    var picked = 0
    for _ in 0..<5_000 {
      let candidates = (0..<Int.random(in: 0...6, using: &rng)).map { _ in Self.name(&rng) }
      let query = Self.query(among: candidates, &rng)
      let key = NameMatch.normalized(query)
      let tiers = candidates.compactMap { candidate -> (key: String, tier: Tier)? in
        let candidateKey = NameMatch.normalized(candidate)
        guard !key.isEmpty, !candidateKey.isEmpty, let tier = Tier(key: candidateKey, query: key) else {
          return nil
        }
        return (candidateKey, tier)
      }
      let context = "\(query) among \(candidates)"
      guard let best = NameMatch.best(for: query, among: candidates) else {
        #expect(tiers.isEmpty, "nothing picked though \(tiers) match: \(context)")
        continue
      }
      picked += 1
      #expect(candidates.contains(best), "\(context)")
      let bestKey = NameMatch.normalized(best)
      guard let bestTier = Tier(key: bestKey, query: key) else {
        Issue.record("picked \(best), which doesn't match: \(context)")
        continue
      }
      for other in tiers {
        #expect(other.tier >= bestTier, "\(other.key) matches better than \(best): \(context)")
        if other.tier == bestTier, bestTier != .exact {
          #expect(other.key.count >= bestKey.count, "\(other.key) is shorter than \(best): \(context)")
        }
      }
    }
    // The generator has to reach a pick, not only the misses.
    #expect(picked > 1_000)
  }

  @Test("case, accents and a trailing ellipsis or .app in the query don't change the pick")
  func foldingInvariance() {
    var rng = Seeded(name: "NameMatch.folding")
    for _ in 0..<3_000 {
      let candidates = (0..<Int.random(in: 1...6, using: &rng)).map { _ in Self.name(&rng) }
      let query = Self.query(among: candidates, &rng)
      let expected = NameMatch.best(for: query, among: candidates)
      // The suffixes go on the folded query: one already ending ".app" keeps it under a "…".
      let key = NameMatch.normalized(query)
      let variants = [
        query.uppercased(), query.lowercased(), query.replacingOccurrences(of: "e", with: "é"), " " + query + " ",
        key + "…", key + "...", key + ".app",
      ]
      for variant in variants {
        #expect(
          NameMatch.best(for: variant, among: candidates) == expected, "\(variant) vs \(query) among \(candidates)")
      }
    }
  }
}
