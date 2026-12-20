import Foundation
import Observation
import UIKit

/// On-device English spelling and contextual completions. Never store text
/// in the App Group or teach the system dictionary what the user types.
@MainActor
@Observable
package final class KeyboardSuggestions {
  /// Only a tap supplies a space. A space typed to accept a correction
  /// belongs to the user and must never be removed before punctuation.
  private struct Edit {
    let original: Input
    let replacement: String
    let suppliedSpace: Bool
  }

  /// The English keyboard supplies these even when UITextChecker has no
  /// spelling fix. Ambiguous forms also need a clause boundary.
  private static let contractions = [
    "im": "I’m", "ive": "I’ve", "cant": "can’t", "wont": "won’t", "thats": "that’s", "whats": "what’s",
  ]
  private static let openingContractions = ["were": "we’re", "ill": "I’ll", "its": "it’s"]

  /// Keep the toolbar compact between words, even when there are no suggestions.
  private var typingDocument: UUID?
  package var isTyping: Bool { typingDocument != nil }

  package private(set) var choices: [String] = []
  package private(set) var correction: String?
  @ObservationIgnored var spellingOverride: ((String) -> (guesses: [String], completions: [String]))?
  @ObservationIgnored private lazy var checker: UITextChecker = {
    let service = UITextChecker()
    // UIKit loads the completion dictionary asynchronously on first use.
    _ = service.completions(forPartialWordRange: NSRange(location: 0, length: 1), in: "a", language: "en_US")
    return service
  }()
  @ObservationIgnored private var vocabulary = KeyboardVocabulary()
  @ObservationIgnored private var lexiconDate: Date?
  @ObservationIgnored private var lexiconObserver: DarwinObserver?
  @ObservationIgnored private var input: Input?
  @ObservationIgnored private var edit: Edit?

  package var original: String? { input?.word }

  /// Don't edit identifiers, passwords, a selection, or the middle of a word.
  private static func permitsTyping(_ proxy: any UITextDocumentProxy) -> Bool {
    guard !proxy.isPasswordField, proxy.autocorrectionType != .no,
      proxy.selectedText?.isEmpty != false, proxy.textContentType.flatMap(\.self) == nil || proxy.isVoiceNote
    else {
      return false
    }
    switch proxy.keyboardType ?? .default {
    case .default, .webSearch, .twitter, .asciiCapable:
      return true

    default:
      return false
    }
  }

  private static func current(_ proxy: any UITextDocumentProxy) -> Input? {
    guard permitsTyping(proxy), let before = proxy.documentContextBeforeInput else {
      return nil
    }
    let after = String((proxy.documentContextAfterInput ?? "").prefix(12))
    guard after.first.map({ $0.isWhitespace || ".,!?:;)]".contains($0) }) ?? true else {
      return nil
    }
    let tail = before.reversed().prefix(25).prefix { ($0.isASCII && $0.isLetter) || $0 == "’" || $0 == "'" }
    let word = String(tail.reversed())
    let prefix = String(before.dropLast(word.count).suffix(12))
    guard !word.isEmpty || (after.isEmpty && prefix.last == " ") else {
      return nil
    }
    guard word.count <= 24, prefix.last.map({ $0.isWhitespace || "([“\"".contains($0) }) ?? true,
      word.first?.isLetter != false, word.dropFirst().allSatisfy({ $0.isLowercase || $0 == "’" || $0 == "'" })
    else {
      return nil
    }
    let straightQuotes = proxy.smartQuotesType == .no || proxy.keyboardType == .asciiCapable
    let prior = before.dropLast(word.count)
    return Input(
      document: proxy.documentIdentifier,
      word: word,
      prefix: prefix,
      context: String(prior.suffix(32)),
      recent: EnglishUsage.recentWords(before: prior, matching: word),
      after: after,
      straightQuotes: straightQuotes,
      capitalization: proxy.autocapitalizationType ?? .sentences
    )
  }

  func typed(in proxy: any UITextDocumentProxy, terms: @autoclosure () -> [String]) {
    let document = proxy.hasText ? proxy.documentIdentifier : nil
    if typingDocument != document { typingDocument = document }
    if edit != nil, !matchesEdit(in: proxy) { edit = nil }
    guard let current = Self.current(proxy) else {
      clearChoices()
      return
    }
    guard current != input else {
      return
    }
    input = current
    if current.word.isEmpty {
      correction = nil
      choices = EnglishPredictions.after(current.context).map(current.formatted)
      return
    }
    suggest(current, saved: current.word.count > 1 || current.word == "i" ? terms() : [])
  }
}

extension KeyboardSuggestions {
  private func suggest(_ current: Input, saved: [String]) {
    let word = current.word
    let key = word.lowercased()
    let known = vocabulary.contains(key) || saved.contains { $0.caseInsensitiveCompare(word) == .orderedSame }
    let term = saved.first { term in
      word.count > 1 && term.count > word.count && term.lowercased().hasPrefix(key) && term.allSatisfy(\.isLetter)
    }
    let match = vocabulary.shortcut(key) ?? term
    let result = spellingOverride?(word)
    let spelling =
      known || word.count == 1
      ? (guesses: [], misspelled: false)
      : result.map { override in
        (guesses: override.guesses, misspelled: !override.guesses.isEmpty)
      } ?? spellingGuesses(word)
    let guesses = spelling.guesses
    var completions = result?.completions ?? complete(word, after: current.prefix)
    let name = vocabulary.completion(key)
    if known || match != nil || name != nil {
      correction = nil
    } else {
      let possessive = Self.namePossessive(for: word, guesses: guesses) { lower in
        spellingOverride?(lower).guesses ?? spellingGuesses(lower).guesses
      }
      correction =
        possessive.map(current.formatted)
        ?? correction(for: current, guesses: guesses, completions: completions, misspelled: spelling.misspelled)
    }
    // For a typo with only distant continuations (thw → thwarting),
    // offer a closer extension of the correction (the → they). Keep
    // short transpositions like “teh” focused on the fix itself.
    if let correction, !correction.hasPrefix(word), correction.count >= 3, correction.allSatisfy(\.isLetter),
      key.count > 3 || key.sorted() != correction.lowercased().sorted(),
      completions.first.map({ $0.count > key.count + 3 }) ?? true
    {
      let extended = spellingOverride?(correction).completions ?? complete(correction, after: current.prefix)
      if let next = extended.first(where: { $0.count > correction.count }) {
        completions.insert(next, at: 0)
      }
    }
    if correction == nil, match == nil, name == nil {
      completions = EnglishPredictions.diverseCompletions(completions)
    }
    if name == nil, match == nil, !known {
      completions = EnglishUsage.shared.completions(word, after: current.context) + completions
      if word.first?.isUppercase == true || key.count >= 3,
        let recent = current.recent.last(where: { $0.hasPrefix(word) && $0.count > word.count })
      {
        completions.insert(recent, at: 0)
      }
    }
    if let name { completions.insert(name, at: min(1, completions.count)) }
    choices = Self.ranked(current, preferred: correction ?? match, guesses: guesses, completions: completions)
  }

  /// UIKit can flag a typo without offering a guess. The local spelling
  /// rules can still help for that case, but leave valid words alone.
  private func spellingGuesses(_ word: String) -> (guesses: [String], misspelled: Bool) {
    let language = "en_US"
    let range = NSRange(word.startIndex..., in: word)
    guard word.allSatisfy(\.isLetter),
      checker.rangeOfMisspelledWord(
        in: word, range: range, startingAt: 0, wrap: false, language: language
      ) == range
    else {
      return ([], false)
    }
    return (checker.guesses(forWordRange: range, in: word, language: language) ?? [], true)
  }

  private func complete(_ word: String, after prefix: String) -> [String] {
    let partial = NSRange(location: prefix.utf16.count, length: word.utf16.count)
    return checker.completions(forPartialWordRange: partial, in: prefix + word, language: "en_US") ?? []
  }

  /// Caps Lock can change while the same suggestions are on screen.
  /// Keep the user's partial word and saved terms in their original case.
  package func choices(capsLocked: Bool) -> [String] {
    capsLocked && input?.word.isEmpty == true ? choices.map { $0.uppercased() } : choices
  }

  @discardableResult
  package func choose(_ choice: String, in proxy: any UITextDocumentProxy, capsLocked: Bool = false) -> Bool {
    guard choices(capsLocked: capsLocked).contains(choice), let input, input == Self.current(proxy) else {
      reset()
      return false
    }
    replace(input.word, with: choice, in: proxy)
    clearChoices()
    if input.after.isEmpty {
      proxy.insertText(" ")
      edit = Edit(original: input, replacement: choice + " ", suppliedSpace: true)
      typed(in: proxy, terms: [])
    }
    return true
  }

  package func correct(before separator: String, in proxy: any UITextDocumentProxy) {
    guard separator.count == 1, " .,!?:;".contains(separator) else {
      return
    }
    if edit?.suppliedSpace == true, separator != " ", matchesEdit(in: proxy) {
      edit = nil
      proxy.deleteBackward()
      clearChoices()
      return
    }
    guard let input, let correction, input == Self.current(proxy),
      separator == " " || !correction.hasPrefix(input.word)
    else {
      return
    }
    replace(input.word, with: correction, in: proxy)
    edit = Edit(original: input, replacement: correction + separator, suppliedSpace: false)
    clearChoices()
  }

  private func replace(_ word: String, with choice: String, in proxy: any UITextDocumentProxy) {
    let shared = zip(word, choice).prefix(while: ==).count
    for _ in word.dropFirst(shared) { proxy.deleteBackward() }
    if choice.count > shared { proxy.insertText(String(choice.dropFirst(shared))) }
  }

  private func matchesEdit(in proxy: any UITextDocumentProxy) -> Bool {
    guard let edit, Self.permitsTyping(proxy),
      proxy.documentIdentifier == edit.original.document,
      String((proxy.documentContextAfterInput ?? "").prefix(12)) == edit.original.after
    else {
      return false
    }
    return proxy.documentContextBeforeInput?.hasSuffix(edit.original.prefix + edit.replacement) == true
  }

  package func undo(in proxy: any UITextDocumentProxy) -> Bool {
    guard let edit, !edit.suppliedSpace, matchesEdit(in: proxy) else {
      return false
    }
    self.edit = nil
    clearChoices()
    replace(edit.replacement, with: edit.original.word, in: proxy)
    return true
  }

  func invalidateIfMoved(in proxy: (any UITextDocumentProxy)?) {
    guard let proxy else {
      reset()
      return
    }
    if let typingDocument, !proxy.hasText || typingDocument != proxy.documentIdentifier {
      reset()
      return
    }
    if input != nil, input != Self.current(proxy) { clearChoices() }
    if edit != nil, !matchesEdit(in: proxy) { edit = nil }
  }

  private func clearChoices() {
    input = nil
    if !choices.isEmpty { choices = [] }
    correction = nil
  }

  package func reset() {
    typingDocument = nil
    clearChoices()
    edit = nil
  }
}

extension KeyboardSuggestions {
  private func correction(for input: Input, guesses: [String], completions: [String], misspelled: Bool) -> String? {
    let key = input.word.lowercased()
    if input.word == "i" {
      return "I"
    }
    if let contraction = Self.contractions[key] {
      return input.formatted(contraction)
    }
    if let contraction = Self.openingContractions[key] {
      return input.after.isEmpty && EnglishPredictions.startsClause(after: input.prefix)
        ? input.formatted(contraction) : nil
    }
    if key.last == "s", guesses.first?.lowercased() == key {
      return nil
    }
    let normalized = key.replacingOccurrences(of: "’", with: "'")
    if normalized.hasPrefix("i'"), EnglishUsage.shared.frequency[normalized] != nil, input.word.first == "i" {
      return input.formatted(EnglishUsage.display(normalized))
    }
    if input.after.isEmpty, misspelled || (normalized.contains("'") && !normalized.hasSuffix("'s")) {
      if let alternative = contextualCorrection(input, key: normalized, guesses: guesses, completions: completions) {
        return input.formatted(alternative)
      }
      // Never substitute a different name for one the user typed.
      if input.word.first?.isUppercase == true, key.count >= 4, guesses.first?.first?.isUppercase == true {
        return nil
      }
    }
    return systemCorrection(input, key: key, guesses: guesses, completions: completions)
  }

  private func systemCorrection(_ input: Input, key: String, guesses: [String], completions: [String]) -> String? {
    // Only the spelling check supplies guesses. Never extend a valid word
    // just because the dictionary has longer words beginning with it.
    guard let guess = guesses.first else {
      return nil
    }
    let candidate = input.formatted(guess)
    if EnglishPredictions.nearbyCorrection(key, candidate.lowercased(), completions: completions)
      || Self.removesDuplicate(key, to: candidate.lowercased())
    {
      return candidate
    }
    if input.after.isEmpty, let completion = EnglishPredictions.completion(key, after: input.prefix, from: completions)
    {
      return input.formatted(completion)
    }
    let alternative = Self.preferredAlternative(key, guesses: guesses, completions: completions) {
      let title = key.capitalized
      if let spellingOverride {
        return spellingOverride(title).guesses
      }
      return checker.guesses(forWordRange: NSRange(title.startIndex..., in: title), in: title, language: "en_US") ?? []
    }
    if let alternative {
      return input.formatted(alternative)
    }
    guard Self.isCloseCorrection(input.word, candidate) else {
      return nil
    }
    // A partial word like “tomor” can be one substitution away from
    // “tumor”. Prefer a real continuation over changing or dropping a
    // letter. Retain corrections for transpositions and missing letters.
    if candidate.count <= key.count, candidate.lowercased().sorted() != key.sorted(),
      completions.contains(where: { $0.count > key.count && $0.lowercased().hasPrefix(key) }),
      !(key.count == 4 && EnglishPredictions.adjacentSubstitution(key, candidate.lowercased()))
    {
      return nil
    }
    return candidate
  }
}

extension KeyboardSuggestions {
  /// Start the dictionary before the first key. Reuse the hourly lexicon
  /// snapshot, including a first refresh that lands after the keyboard opens.
  package func prepare(store: SharedStore?) {
    reset()
    _ = checker
    lexiconObserver = nil
    guard let store else {
      vocabulary = KeyboardVocabulary()
      lexiconDate = nil
      return
    }
    lexiconObserver = store.observe(BlurtShared.Signal.lexicon) { [weak self] in
      Task { @MainActor in
        guard let self, self.lexiconObserver != nil else {
          return
        }
        self.loadVocabulary(store)
      }
    }
    loadVocabulary(store)
  }

  private func loadVocabulary(_ store: SharedStore) {
    guard let date = store.lexiconRefreshedAt, date != lexiconDate else {
      return
    }
    vocabulary = KeyboardVocabulary(store.read([LexiconEntry].self, forKey: BlurtShared.Key.lexicon) ?? [])
    lexiconDate = date
  }
}
