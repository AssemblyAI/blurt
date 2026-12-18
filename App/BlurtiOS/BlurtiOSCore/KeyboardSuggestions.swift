import Foundation
import Observation
import UIKit

/// On-device English spelling for the current word only. Never store text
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

    /// Format before ranking so straight and curly variants share one slot.
    func formatted(_ candidate: String) -> String {
      let from = straightQuotes ? "’" : "'"
      let text =
        candidate.contains(from)
        ? candidate.replacingOccurrences(of: from, with: straightQuotes ? "'" : "’") : candidate
      return word.first?.isUppercase == true ? text.prefix(1).uppercased() + text.dropFirst() : text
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
  @ObservationIgnored private lazy var checker = UITextChecker()
  @ObservationIgnored private var input: Input?
  @ObservationIgnored private var edit: Edit?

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
    let word = String(before.reversed().prefix(25).prefix { $0.isASCII && $0.isLetter }.reversed())
    let prefix = String(before.dropLast(word.count).suffix(12))
    guard (2...24).contains(word.count), prefix.last.map({ $0.isWhitespace || "([“\"".contains($0) }) ?? true,
      word.dropFirst().allSatisfy(\.isLowercase)
    else {
      return nil
    }
    let straightQuotes = proxy.smartQuotesType == .no || proxy.keyboardType == .asciiCapable
    return Input(
      document: proxy.documentIdentifier, word: word, prefix: prefix, after: after, straightQuotes: straightQuotes
    )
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

  /// Preserve saved capitalization. A literal continuation gets the first
  /// open slot before a spelling guess that changes what was typed.
  private static func ranked(_ input: Input, preferred: String?, guesses: [String], completions: [String]) -> [String] {
    var words = [input.word]
    if let preferred { words.append(preferred) }
    for option in completions.prefix(1) + guesses + completions.dropFirst() {
      let candidate = input.formatted(option)
      guard !words.contains(where: { $0.caseInsensitiveCompare(candidate) == .orderedSame }),
        !candidate.contains(where: \.isWhitespace)
      else { continue }
      words.append(candidate)
      if words.count == 3 { break }
    }
    return words
  }

  private static func correction(for input: Input, guess: String?) -> String? {
    let key = input.word.lowercased()
    if let contraction = contractions[key] {
      return input.formatted(contraction)
    }
    if let contraction = openingContractions[key] {
      return input.prefix.isEmpty && input.after.isEmpty ? input.formatted(contraction) : nil
    }
    guard let candidate = guess.map(input.formatted), isCloseCorrection(input.word, candidate) else {
      return nil
    }
    return candidate
  }

  func typed(in proxy: any UITextDocumentProxy, terms: @autoclosure () -> [String]) {
    let document = proxy.hasText ? proxy.documentIdentifier : nil
    if typingDocument != document { typingDocument = document }
    guard let current = Self.current(proxy) else {
      clearChoices()
      if edit != nil, !matchesEdit(in: proxy) { edit = nil }
      return
    }
    edit = nil
    guard current != input else {
      return
    }
    input = current
    let word = current.word
    let saved = terms()
    let known = saved.contains { $0.caseInsensitiveCompare(word) == .orderedSame }
    let prefix = word.lowercased()
    let match = saved.first { term in
      term.count > word.count && term.lowercased().hasPrefix(prefix) && term.allSatisfy(\.isLetter)
    }
    let result = spellingOverride?(word) ?? lookup(word, known: known)
    let guesses = known ? [] : result.guesses
    correction = known || match != nil ? nil : Self.correction(for: current, guess: guesses.first)
    choices = Self.ranked(current, preferred: correction ?? match, guesses: guesses, completions: result.completions)
  }

  private func lookup(_ word: String, known: Bool) -> (guesses: [String], completions: [String]) {
    let language = "en_US"
    let range = NSRange(word.startIndex..., in: word)
    let misspelled =
      !known
      && checker.rangeOfMisspelledWord(
        in: word, range: range, startingAt: 0, wrap: false, language: language
      ) == range
    let guesses = misspelled ? checker.guesses(forWordRange: range, in: word, language: language) ?? [] : []
    let completions = checker.completions(forPartialWordRange: range, in: word, language: language) ?? []
    return (guesses, completions)
  }

  package func choose(_ choice: String, in proxy: any UITextDocumentProxy) {
    guard choices.contains(choice), let input, input == Self.current(proxy) else {
      reset()
      return
    }
    replace(input.word, with: choice, in: proxy)
    clearChoices()
    if input.after.isEmpty {
      proxy.insertText(" ")
      edit = Edit(original: input, replacement: choice + " ", suppliedSpace: true)
    }
  }

  package func correct(before separator: String, in proxy: any UITextDocumentProxy) {
    guard separator.count == 1, " .,!?:;".contains(separator) else {
      return
    }
    if edit?.suppliedSpace == true, separator != " ", matchesEdit(in: proxy) {
      edit = nil
      proxy.deleteBackward()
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
    replace(edit.replacement, with: edit.original.word, in: proxy)
    return true
  }

  func invalidateIfMoved(in proxy: (any UITextDocumentProxy)?) {
    guard let proxy else {
      reset()
      return
    }
    if let typingDocument, typingDocument != proxy.documentIdentifier || !proxy.hasText {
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

  func reset() {
    typingDocument = nil
    clearChoices()
    edit = nil
  }
}
