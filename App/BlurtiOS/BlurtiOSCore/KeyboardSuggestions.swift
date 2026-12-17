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
  }

  package private(set) var choices: [String] = []
  package private(set) var correction: String?
  @ObservationIgnored var spellingOverride: ((String) -> (guesses: [String], completions: [String]))?
  @ObservationIgnored private lazy var checker = UITextChecker()
  @ObservationIgnored private var input: Input?
  @ObservationIgnored private var undoable: (original: Input, replacement: String)?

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
    return Input(document: proxy.documentIdentifier, word: word, prefix: prefix, after: after)
  }

  /// Auto-apply only a close spelling correction. Completions always require a tap.
  static func isCloseCorrection(_ word: String, _ guess: String) -> Bool {
    // Only accept an apostrophe supplied by the system for a misspelling.
    // Never infer a contraction from valid words like "well" or "were".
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

  private static func cased(_ candidate: String, like word: String) -> String {
    word.first?.isUppercase == true ? candidate.prefix(1).uppercased() + candidate.dropFirst() : candidate
  }

  /// Preserve saved capitalization. A literal continuation gets the first
  /// open slot before a spelling guess that changes what was typed.
  private static func ranked(_ word: String, saved: String?, guesses: [String], completions: [String]) -> [String] {
    var words = saved.map { [$0] } ?? []
    for candidate in completions.prefix(1) + guesses + completions.dropFirst() {
      guard candidate.caseInsensitiveCompare(word) != .orderedSame,
        !words.contains(where: { $0.caseInsensitiveCompare(candidate) == .orderedSame }),
        !candidate.contains(where: \.isWhitespace)
      else { continue }
      words.append(cased(candidate, like: word))
      if words.count == 2 { break }
    }
    return words
  }

  func typed(in proxy: any UITextDocumentProxy, terms: @autoclosure () -> [String]) {
    guard let current = Self.current(proxy) else {
      clearChoices()
      if !canUndo(in: proxy) { undoable = nil }
      return
    }
    undoable = nil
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
    let result = spellingOverride?(word) ?? lookup(word, known: known, allowCorrection: match == nil)
    let guesses = known ? [] : result.guesses
    if match == nil, let replacement = guesses.first.map({ Self.cased($0, like: word) }),
      Self.isCloseCorrection(word, replacement)
    {
      correction = replacement
      choices = [word, replacement]
    } else {
      correction = nil
      choices = Self.ranked(word, saved: match, guesses: guesses, completions: result.completions)
    }
  }

  private func lookup(
    _ word: String, known: Bool, allowCorrection: Bool
  ) -> (guesses: [String], completions: [String]) {
    let language = "en_US"
    let range = NSRange(word.startIndex..., in: word)
    let misspelled =
      !known
      && checker.rangeOfMisspelledWord(
        in: word, range: range, startingAt: 0, wrap: false, language: language
      ) == range
    let guesses = misspelled ? checker.guesses(forWordRange: range, in: word, language: language) ?? [] : []
    // Both slots are already occupied by the original and the correction.
    if allowCorrection, let guess = guesses.first, Self.isCloseCorrection(word, Self.cased(guess, like: word)) {
      return (guesses, [])
    }
    let completions = checker.completions(forPartialWordRange: range, in: word, language: language) ?? []
    return (guesses, completions)
  }

  package func choose(_ choice: String, in proxy: any UITextDocumentProxy) {
    guard choices.contains(choice), let input, input == Self.current(proxy) else {
      reset()
      return
    }
    replace(input.word, with: choice, in: proxy)
    reset()
    if input.after.isEmpty { proxy.insertText(" ") }
  }

  package func correct(before separator: String, in proxy: any UITextDocumentProxy) {
    guard let input, let correction, separator.count == 1, " .,!?:;".contains(separator),
      input == Self.current(proxy)
    else {
      return
    }
    replace(input.word, with: correction, in: proxy)
    undoable = (input, correction + separator)
    clearChoices()
  }

  private func replace(_ word: String, with choice: String, in proxy: any UITextDocumentProxy) {
    let shared = zip(word, choice).prefix(while: ==).count
    for _ in word.dropFirst(shared) { proxy.deleteBackward() }
    if choice.count > shared { proxy.insertText(String(choice.dropFirst(shared))) }
  }

  private func canUndo(in proxy: any UITextDocumentProxy) -> Bool {
    guard let (original, replacement) = undoable, Self.permitsTyping(proxy),
      proxy.documentIdentifier == original.document,
      String((proxy.documentContextAfterInput ?? "").prefix(12)) == original.after
    else {
      return false
    }
    return proxy.documentContextBeforeInput?.hasSuffix(original.prefix + replacement) == true
  }

  package func undo(in proxy: any UITextDocumentProxy) -> Bool {
    guard let (original, replacement) = undoable, canUndo(in: proxy) else {
      return false
    }
    reset()
    replace(replacement, with: original.word, in: proxy)
    return true
  }

  func invalidateIfMoved(in proxy: (any UITextDocumentProxy)?) {
    guard let proxy else {
      reset()
      return
    }
    if input != nil, input != Self.current(proxy) { clearChoices() }
    if undoable != nil, !canUndo(in: proxy) { undoable = nil }
  }

  private func clearChoices() {
    input = nil
    if !choices.isEmpty { choices = [] }
    correction = nil
  }

  func reset() {
    clearChoices()
    undoable = nil
  }
}
