// mutate-not-target: thresholds over the bundled model's scores; KeyboardCorrectionTests types the cases.
import Foundation

/// Slips the word rule cannot see one word at a time: a Space missed beside a typo,
/// Shift held a letter too long, and another mark struck for an apostrophe.
nonisolated extension KeyboardSuggestions {
  /// Texting and technical shorthand: never a typo, however close a word is ("thx" is not "the").
  static let shorthand = Set(
    """
    afaik asap atm bc bday brb bruh btw cuz dm dms fam ffs fomo fr ftw fwiw fyi gg gm gn gonna gotta \
    hbu hmu hmm idc idk iirc ikr ily imho imo irl istg jk kinda lmao lmk lol lmfao mk nah ngl np npm nvm \
    ofc omg omw plz pls ppl rn rofl smh sry tbh tbt tfw thx tldr tmi tmrw ttyl ty tysm wanna wbu wtf \
    wth wya wyd min mins hr hrs xoxo ya yall yeet yep yolo yup api apis app apps cli css csv git gpt gui html http \
    ide ios json llm pdf png repo sdk sql ssh url usb vpn wifi xml yaml
    """
    .split(separator: " ").map(String.init)
  )

  /// Words that keep two leading capitals, and the few real words left when an "s" follows two:
  /// "TVs" is a plural, "HIs" is a slip.
  private static let capitalized: Set = ["phd", "ipad", "iphone", "ipod", "imac", "ios", "ebay", "djing"]
  private static let singular: Set = ["was", "his", "has", "yes"]
  private static let marked = Set(contractions.values)
  /// The marks beside the apostrophe on the 123 page, and a hardware keyboard's semicolon.
  private static let slippedMarks = ";\"“”!"

  /// Shift held one letter too long ("THe").
  static func heldShift(_ word: String) -> Bool {
    let tail = word.dropFirst(2)
    let key = word.lowercased()
    return !tail.isEmpty && word.prefix(2).allSatisfy(\.isUppercase) && tail.allSatisfy(\.isLowercase)
      && (tail != "s" || singular.contains(key)) && !capitalized.contains(key)
  }

  /// The stem of a contraction whose apostrophe may just have been struck as another mark:
  /// "wouldn" waits for the letters after "wouldn;". A lone "i" still gets its capital.
  static func awaitsMark(_ word: String, before separator: String) -> Bool {
    let stem = word.lowercased()
    return stem != "i" && slippedMarks.contains(separator) && marked.contains { $0.hasPrefix(stem + "'") }
  }

  /// A contraction typed with a neighbour of the apostrophe on the 123 page, or with a
  /// hardware keyboard's semicolon ("don;t"), at the end of `text`.
  static func mismarked(endOf text: String) -> String? {
    let tail = text.reversed().prefix { ($0.isASCII && $0.isLetter) || slippedMarks.contains($0) }
    let typed = String(tail.reversed())
    guard typed.count(where: slippedMarks.contains) == 1, let last = typed.last, last.isLetter,
      marked.contains(spelled(typed))
    else {
      return nil
    }
    return typed
  }

  /// A typed word as the model spells it.
  static func spelled(_ word: String) -> String {
    String(word.lowercased().map { $0 == "’" || slippedMarks.contains($0) ? "'" : $0 })
  }
}

nonisolated extension NextPiece {
  /// Two words run together with a slip in one ("youlatwr"): one half is a common word as typed, the
  /// other one edit from a listed word. Each reading's score is the slip's log-probability; the likeliest
  /// few by that and by how common both words are.
  func looseSplits(of typed: String, through channel: TypingChannel, keep: Int = 6) -> [(words: [String], slip: Float)]
  {
    func prior(_ word: String) -> Float { -0.5 * log(Float((real[word] ?? real.count) + 2)) }
    var found: [[String]: (rank: Float, slip: Float)] = [:]
    func consider(whole: String, slipped: String, wholeFirst: Bool) {
      guard slipped.count > 2, whole.count > 1 || whole == "a" || whole == "i", real[whole] ?? .max < 5_000 else {
        return
      }
      for word in neighbours(of: slipped)
      where word.count > 2 && known.contains(word) && KeyboardSuggestions.contractions[word] == nil {
        let slip = channel.score(of: slipped, meaning: word)
        let rank = slip + prior(word) + prior(whole)
        let words = wholeFirst ? [whole, word] : [word, whole]
        if rank > found[words]?.rank ?? -.infinity { found[words] = (rank: rank, slip: slip) }
      }
    }
    for cut in 1..<max(typed.count, 1) {
      let head = String(typed.prefix(cut))
      let tail = String(typed.dropFirst(cut))
      consider(whole: head, slipped: tail, wholeFirst: true)
      consider(whole: tail, slipped: head, wholeFirst: false)
    }
    // Equal ranks fall back to spelling, so the same letters always read the same way.
    let ranked = found.sorted { one, other in
      one.value.rank == other.value.rank
        ? one.key.joined(separator: " ") < other.key.joined(separator: " ")
        : one.value.rank > other.value.rank
    }
    return ranked.prefix(keep).map { (words: $0.key, slip: $0.value.slip) }
  }
}

nonisolated extension KeyboardSuggestions.Reading {
  /// A missed Space with a slip in one of the two words, for a run of letters on no list. The two
  /// words must beat every one-word reading, the letters as typed included, by a lead.
  static func looseSplit(
    _ heard: Heard, among others: [NextPiece.Candidate], by model: NextPiece, rule: KeyboardSuggestions.Rule
  ) -> [String] {
    guard let lead = rule.loose, let channel = rule.channel, !heard.listed, heard.key.count > 5 else {
      return []
    }
    var top: (words: [String], score: Float)?
    for reading in model.looseSplits(of: heard.key, through: channel) {
      let plain = model.score(ofAll: reading.words, after: heard.before, typed: false)
      let score = reading.slip + plain
      if plain >= rule.looseFluent * Float(reading.words.count), score > top?.score ?? -.infinity {
        top = (words: reading.words, score: score)
      }
    }
    guard let top, !Task.isCancelled else {
      return []
    }
    let alone = candidatePool(heard, others: others, by: model, through: channel, rule: rule).union([heard.key])
    let limit: Float = top.score - lead
    let beaten = alone.allSatisfy { word in
      let slip: Float = channel.score(of: heard.key, meaning: word)
      // The model's score is never above zero, so a slip this unlikely already loses.
      if slip < limit {
        return true
      }
      return slip + model.score(of: word, after: heard.before, typed: "") < limit
    }
    return beaten ? top.words : []
  }
}
