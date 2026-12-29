import Foundation
import Testing

@testable import BlurtiOSCore

@MainActor
@Suite("Bundled word-piece model")
struct NextPieceTests {
  private func model() throws -> NextPiece {
    let plugins = try #require(Bundle.main.builtInPlugInsURL)
    return try NextPiece(folder: plugins.appending(path: "BlurtKeyboard.appex/NextWord"))
  }

  @Test("Words split into the pieces the training tokenizer gives")
  func pieces() throws {
    let model = try model()
    #expect(model.pieces(of: "tomorrow") == [1_663])
    #expect(model.pieces(of: "don't") == [228])
    #expect(model.pieces(of: "unbelievable") == [182, 8_042])
    #expect(model.pieces(of: "xqzv") == [26, 19, 28, 54])
    #expect(model.read("I am going to the ") == [1, 42, 208, 275, 62, 65])
  }

  @Test("Score cache distinguishes trailing unknown tokens from zero padding")
  func scoreCacheIncludesSeenCount() throws {
    let model = try model()
    let short = model.scores(after: [NextPiece.start, 10, 20], part: [], typed: [])
    let withUnknown = model.scores(after: [NextPiece.start, 10, 20, 0], part: [], typed: [])
    #expect(!short.isEmpty)
    #expect(!withUnknown.isEmpty)
    #expect(short != withUnknown)
  }

  @Test("Empty context and part return no scores instead of indexing -1")
  func emptySeenReturnsEmptyScores() throws {
    let model = try model()
    #expect(model.scores(after: [], part: [], typed: []).isEmpty)
  }

  @Test("Suggestions match the reference search")
  func suggestions() throws {
    let model = try model()
    func words(_ context: String, _ typed: String) -> [String] {
      model.suggest(after: model.read(context), typed: typed, keep: 3).map(\.word)
    }
    #expect(words("I am going to the ", "") == ["park", "beach", "library"])
    #expect(words("I will see you ", "tom") == ["tomorrow", "tonight", "tom"])
    #expect(words("Thank you so ", "mcuh").first == "much")
    #expect(words("What are you ", "doign").first == "doing")
  }

  @Test("Letter edits count adds, drops, changes and swaps")
  func edits() {
    #expect(NextPiece.edits("recieved", "received") == 1)
    #expect(NextPiece.edits("tommorow", "tomorrow") == 2)
    #expect(NextPiece.edits("dont", "don't") == 1)
    #expect(NextPiece.edits("the", "the") == 0)
    #expect(NextPiece.edits("", "ab") == 2)
    // The first two letters swap as any other pair does.
    #expect(NextPiece.edits("hte", "the") == 1)
  }

  @Test("The real-word list supplies the commonest words one edit away")
  func neighbours() throws {
    let model = try model()
    #expect(model.real["the"] == 0)
    #expect(model.real["parliament"] != nil)
    #expect(model.real["parliment"] == nil)
    #expect(model.neighbours(of: "parliment").first == "parliament")
    let neighbours = model.neighbours(of: "teh")
    #expect(neighbours.first == "the")
    #expect(neighbours.count == Set(neighbours).count)
    #expect(!neighbours.contains("teh"))
    // A struck key changed for another, not only added, dropped or swapped.
    #expect(neighbours.contains("ten"))
    let ranks = neighbours.compactMap { model.real[$0] }
    #expect(ranks.count == neighbours.count)
    #expect(ranks == ranks.sorted())
    // Two letters swapped ahead of the last one.
    #expect(model.neighbours(of: "hte").contains("the"))
  }

  @Test("A run of letters reads as two or three listed words, over a key struck for Space")
  func splits() throws {
    let model = try model()
    #expect(model.splits(of: "alot") == [["a", "lot"]])
    #expect(model.splits(of: "seeyousoon") == [["see", "you", "soon"]])
    #expect(model.splits(of: "goodbmorning") == [["good", "morning"]])
    #expect(model.splits(of: "iam") == [["i", "am"]])
    #expect(model.splits(of: "hello").isEmpty)
    // "thank you very much" is four words, one more than a run is read as.
    #expect(model.splits(of: "thankbyouverymuch").isEmpty)
  }

  @Test("The best few scores are picked in order, ties keeping the earlier one")
  func best() {
    #expect(NextPiece.best(3, of: [0.1, 0.9, -1, 0.9, 0.5]) == [1, 3, 4])
    #expect(NextPiece.best(2, of: [-.infinity, -2]) == [1, 0])
    #expect(NextPiece.best(4, of: [1, 2]) == [1, 0])
    #expect(NextPiece.best(2, of: []).isEmpty)
  }

  @Test("Trie finds common prefixes and two-edit Damerau-Levenshtein neighbours")
  func trieLookup() throws {
    let model = try model()
    let prefixes = model.trie.prefixes(of: "tomorr", limit: 4)
    #expect(prefixes.contains("tomorrow"))
    #expect(!prefixes.contains("tomorr"))
    #expect(model.trie.prefixes(of: "", limit: 4).isEmpty)
    let twoEdit = model.trie.withinEdits(2, of: "tommorow", limit: 8)
    #expect(twoEdit.contains("tomorrow"))
    #expect(!twoEdit.contains("tommorow"))
    #expect(model.trie.withinEdits(0, of: "tomorrow", limit: 4).isEmpty)
  }

  @Test("Trie answers come commonest first, capped, however the list is ordered")
  func trieOrder() {
    let trie = NextPieceTrie(words: [
      ("then", 5), ("theory", 9), ("they", 2), ("the", 0), ("them", 3), ("there", 4), ("to", 1),
      ("ten", 6), ("tea", 7), ("hat", 8), ("then", 12), ("", 13), ("cat", 10), ("act", 11), ("they", 1_000),
    ])
    #expect(trie.prefixes(of: "the", limit: 10) == ["they", "them", "there", "then", "theory"])
    #expect(trie.prefixes(of: "the", limit: 3) == ["they", "them", "there"])
    #expect(trie.prefixes(of: "t", limit: 2) == ["the", "to"])
    for (prefix, limit) in [("then", 3), ("thx", 3), ("x", 3), ("the", 0)] {
      #expect(trie.prefixes(of: prefix, limit: limit).isEmpty)
    }
    #expect(trie.withinEdits(1, of: "teh", limit: 10) == ["the", "ten", "tea"])
    #expect(trie.withinEdits(1, of: "teh", limit: 2) == ["the", "ten"])
    #expect(trie.withinEdits(1, of: "the", limit: 10) == ["they", "them", "then"])
    #expect(trie.withinEdits(2, of: "the", limit: 10) == ["to", "they", "them", "there", "then", "ten", "tea"])
    #expect(trie.withinEdits(2, of: "the", limit: 3) == ["to", "they", "them"])
    // Swapped neighbours are one edit; two changed letters are not.
    #expect(trie.withinEdits(1, of: "atc", limit: 10) == ["act"])
    #expect(trie.withinEdits(1, of: "tac", limit: 10).isEmpty)
    #expect(trie.withinEdits(1, of: "teh", limit: 0).isEmpty)
    #expect(trie.withinEdits(1, of: "", limit: 10).isEmpty)
    #expect(NextPieceTrie(words: []).prefixes(of: "a", limit: 3).isEmpty)
  }
}
