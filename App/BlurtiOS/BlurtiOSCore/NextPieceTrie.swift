// mutate-not-target: a quarter of its mutants move a bound that only prunes, or a tie no two ranks have.
/// A compact character trie over the keyboard's common words (`known`), supporting
/// instant prefix lookup for bar completions and exact Damerau-Levenshtein distance-2
/// search for multi-slip typos.
nonisolated struct NextPieceTrie: Sendable {
  private struct Node: Sendable {
    var children: [(letter: UInt8, node: Int)] = []
    /// Best (lowest) lexicon rank among words ending at this node, or `Int.max`.
    var rank: Int = .max
    /// Word stored at this node when `rank < .max`.
    var word: String?
    /// Lowest rank of any word in this subtree, for pruning prefix collection.
    var bestSubtreeRank: Int = .max
  }

  private let nodes: [Node]

  init(words: [(word: String, rank: Int)]) {
    var built = [Node()]
    built.reserveCapacity(words.count * 3)
    for (word, rank) in words where !word.isEmpty {
      var cursor = 0
      if rank < built[cursor].bestSubtreeRank { built[cursor].bestSubtreeRank = rank }
      for byte in word.utf8 {
        if let existing = built[cursor].children.first(where: { $0.letter == byte }) {
          cursor = existing.node
        } else {
          let next = built.count
          built.append(Node())
          built[cursor].children.append((letter: byte, node: next))
          cursor = next
        }
        if rank < built[cursor].bestSubtreeRank { built[cursor].bestSubtreeRank = rank }
      }
      if rank < built[cursor].rank {
        built[cursor].rank = rank
        built[cursor].word = word
      }
    }
    nodes = built
  }

  /// Up to `limit` commonest words strictly longer than `prefix` that begin with it.
  func prefixes(of prefix: String, limit: Int) -> [String] {
    guard !prefix.isEmpty, limit > 0, !nodes.isEmpty else {
      return []
    }
    var cursor = 0
    for byte in prefix.utf8 {
      guard let next = nodes[cursor].children.first(where: { $0.letter == byte }) else {
        return []
      }
      cursor = next.node
    }
    var best: [(rank: Int, word: String)] = []
    func collect(_ index: Int, skipSelf: Bool) {
      let node = nodes[index]
      if best.count == limit, node.bestSubtreeRank >= best[limit - 1].rank {
        return
      }
      if !skipSelf, let word = node.word {
        let slot = best.firstIndex { node.rank < $0.rank } ?? best.count
        if slot < limit {
          best.insert((node.rank, word), at: slot)
          if best.count > limit { best.removeLast() }
        }
      }
      for child in node.children {
        collect(child.node, skipSelf: false)
      }
    }
    collect(cursor, skipSelf: true)
    return best.map(\.word)
  }

  /// Every word in the trie within Damerau-Levenshtein distance `maxEdits` of `word`
  /// (excluding `word` itself), commonest first, capped at `limit`.
  func withinEdits(_ maxEdits: Int, of word: String, limit: Int) -> [String] {
    guard maxEdits > 0, limit > 0, !word.isEmpty, !nodes.isEmpty else {
      return []
    }
    let target = Array(word.utf8)
    let width = target.count
    let rootRow = Array(0...width)
    var found: [(rank: Int, word: String)] = []

    func search(_ index: Int, letter: UInt8, prevLetter: UInt8, prevRow: [Int], prevPrevRow: [Int]) {
      let node = nodes[index]
      if found.count == limit, node.bestSubtreeRank >= found[limit - 1].rank {
        return
      }
      var row = [Int](repeating: 0, count: width + 1)
      row[0] = prevRow[0] + 1
      var rowMin = row[0]
      for col in 1...width {
        let cost = target[col - 1] == letter ? 0 : 1
        var val = min(prevRow[col] + 1, row[col - 1] + 1, prevRow[col - 1] + cost)
        if !prevPrevRow.isEmpty, col > 1, letter == target[col - 2], prevLetter == target[col - 1] {
          val = min(val, prevPrevRow[col - 2] + 1)
        }
        row[col] = val
        if val < rowMin { rowMin = val }
      }
      if row[width] <= maxEdits, let match = node.word, match != word {
        let slot = found.firstIndex { node.rank < $0.rank } ?? found.count
        if slot < limit {
          found.insert((node.rank, match), at: slot)
          if found.count > limit { found.removeLast() }
        }
      }
      guard rowMin <= maxEdits else {
        return
      }
      for child in node.children {
        search(child.node, letter: child.letter, prevLetter: letter, prevRow: row, prevPrevRow: prevRow)
      }
    }

    for child in nodes[0].children {
      search(child.node, letter: child.letter, prevLetter: 0, prevRow: rootRow, prevPrevRow: [])
    }
    return found.map(\.word)
  }
}
