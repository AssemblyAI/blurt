import Foundation
import Observation
import UIKit

/// On-device English spelling and contextual completions. Never store text
/// in the App Group or teach the system dictionary what the user types.
@MainActor
@Observable
package final class KeyboardSuggestions {
  private struct Input: Equatable {
    let document: UUID
    let word: String
    let prefix: String
    let after: String
    let straightQuotes: Bool
    let capitalization: UITextAutocapitalizationType

    /// Format before ranking so straight and curly variants share one slot.
    func formatted(_ candidate: String) -> String {
      let from = straightQuotes ? "’" : "'"
      let text =
        candidate.contains(from)
        ? candidate.replacingOccurrences(of: from, with: straightQuotes ? "'" : "’") : candidate
      // Between words there is no typed letter to carry the field's case.
      if word.isEmpty, capitalization == .allCharacters {
        return text.uppercased()
      }
      let initialCapital = word.first?.isUppercase ?? (capitalization == .words)
      return initialCapital ? text.prefix(1).uppercased() + text.dropFirst() : text
    }
  }

  /// Only a tap supplies a space. A space typed to accept a correction
  /// belongs to the user and must never be removed before punctuation.
  private struct Edit {
    let original: Input
    let replacement: String
    let suppliedSpace: Bool
  }

  /// The English keyboard supplies these even when UITextChecker has no
  /// spelling fix. Only apply ambiguous forms to a word alone in the field.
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
    return Input(
      document: proxy.documentIdentifier,
      word: word,
      prefix: prefix,
      after: after,
      straightQuotes: straightQuotes,
      capitalization: proxy.autocapitalizationType ?? .sentences
    )
  }

  /// Leave spelling guesses behind both literal continuations unless a
  /// correction or saved term already owns the middle slot.
  private static func ranked(_ input: Input, preferred: String?, guesses: [String], completions: [String]) -> [String] {
    var words = [input.word]
    if let preferred { words.append(preferred) }
    let alternatives = preferred == nil ? guesses : []
    for option in completions + alternatives {
      let candidate = input.formatted(option)
      guard !words.contains(where: { $0.caseInsensitiveCompare(candidate) == .orderedSame }),
        !candidate.contains(where: \.isWhitespace)
      else { continue }
      words.append(candidate)
      if words.count == 3 { break }
    }
    return words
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
      choices = EnglishPredictions.after(current.prefix).map(current.formatted)
      return
    }
    suggest(current, saved: current.word.count > 1 || current.word == "i" ? terms() : [])
  }

  private func suggest(_ current: Input, saved: [String]) {
    let word = current.word
    let key = word.lowercased()
    let known = vocabulary.contains(key) || saved.contains { $0.caseInsensitiveCompare(word) == .orderedSame }
    let term = saved.first { term in
      word.count > 1 && term.count > word.count && term.lowercased().hasPrefix(key) && term.allSatisfy(\.isLetter)
    }
    let match = vocabulary.shortcut(key) ?? term
    let result = spellingOverride?(word)
    let guesses = known || word.count == 1 ? [] : result?.guesses ?? spellingGuesses(word)
    var completions = result?.completions ?? complete(word, after: current.prefix)
    let name = vocabulary.completion(key)
    if known || match != nil || name != nil {
      correction = nil
    } else {
      correction =
        namePossessive(for: word, guesses: guesses).map(current.formatted)
        ?? Self.correction(for: current, guess: guesses.first, completions: completions)
    }
    // For a typo with only distant continuations (thw → thwarting),
    // offer a closer extension of the correction (the → they). Keep
    // short transpositions like “teh” focused on the fix itself.
    if let correction, correction.count >= 3, correction.allSatisfy(\.isLetter),
      key.count > 3 || key.sorted() != correction.lowercased().sorted(),
      completions.first.map({ $0.count > key.count + 3 }) ?? true
    {
      let extended = spellingOverride?(correction).completions ?? complete(correction, after: current.prefix)
      if let next = extended.first(where: { $0.count > correction.count }) {
        completions.insert(next, at: 0)
      }
    }
    if let name { completions.insert(name, at: min(1, completions.count)) }
    choices = Self.ranked(current, preferred: correction ?? match, guesses: guesses, completions: completions)
  }

  private func spellingGuesses(_ word: String) -> [String] {
    let language = "en_US"
    let range = NSRange(word.startIndex..., in: word)
    guard word.allSatisfy(\.isLetter),
      checker.rangeOfMisspelledWord(
        in: word, range: range, startingAt: 0, wrap: false, language: language
      ) == range
    else {
      return []
    }
    return checker.guesses(forWordRange: range, in: word, language: language) ?? []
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
    guard let input, let correction, input == Self.current(proxy) else {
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
  private static func correction(for input: Input, guess: String?, completions: [String]) -> String? {
    let key = input.word.lowercased()
    if input.word == "i" {
      return "I"
    }
    if let contraction = contractions[key] {
      return input.formatted(contraction)
    }
    if let contraction = openingContractions[key] {
      return input.prefix.isEmpty && input.after.isEmpty ? input.formatted(contraction) : nil
    }
    guard let candidate = guess.map(input.formatted) else {
      return nil
    }
    if key.count <= 3, EnglishPredictions.nearbyCorrection(key, candidate.lowercased(), completions: completions) {
      return candidate
    }
    guard isCloseCorrection(input.word, candidate) else {
      return nil
    }
    // A partial word like “tomor” can be one substitution away from
    // “tumor”. Prefer a real continuation over changing or dropping a
    // letter. Retain corrections for transpositions and missing letters.
    if candidate.count <= key.count, candidate.lowercased().sorted() != key.sorted(),
      completions.contains(where: { $0.count > key.count && $0.lowercased().hasPrefix(key) })
    {
      return nil
    }
    return candidate
  }

  /// Auto-apply only a close spelling correction. Completions always require a tap.
  static func isCloseCorrection(_ word: String, _ guess: String) -> Bool {
    // For a system spelling guess, the apostrophe must be the only change.
    if guess.contains("'") || guess.contains("’") {
      let bare = guess.filter { $0 != "'" && $0 != "’" }
      return word.count >= 3 && guess.count == word.count + 1 && bare == word
    }
    guard !guess.hasPrefix(word), word.count >= 3, word.first == guess.first, guess.allSatisfy(\.isLetter) else {
      return false
    }
    let source = Array(word)
    let target = Array(guess)
    let index = zip(source, target).prefix(while: ==).count
    let left = source[index...]
    let right = target[index...]
    if left.count != right.count {
      return left.dropFirst().elementsEqual(right) || right.dropFirst().elementsEqual(left)
    }
    if left.dropFirst().elementsEqual(right.dropFirst()) {
      return word.count >= 4
    }
    return left.count >= 2 && left.prefix(2).reversed().elementsEqual(right.prefix(2))
      && left.dropFirst(2).elementsEqual(right.dropFirst(2))
  }

  /// UIKit accepts “Florences”, but flags “florences” and ranks “Florence”
  /// above “Florence's”. Keep literal names like “Frances” when offered.
  private func namePossessive(for word: String, guesses: [String]) -> String? {
    guard word.last == "s", word.count >= 4, word.allSatisfy(\.isLetter) else {
      return nil
    }
    let key = word.lowercased()
    let options = word == key ? guesses : spellingOverride?(key).guesses ?? spellingGuesses(key)
    guard !options.isEmpty, !options.contains(where: { $0.lowercased() == key }) else {
      return nil
    }
    let name = key.dropLast().capitalized
    return options.first { $0 == name + "'s" || $0 == name + "’s" }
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
