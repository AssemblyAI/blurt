import BlurtEngine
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

  /// Keep the toolbar compact between words, even when there are no suggestions.
  private var typingDocument: UUID?
  package var isTyping: Bool { typingDocument != nil }

  package private(set) var choices: [String] = []
  package private(set) var correction: String?
  @ObservationIgnored var spellingOverride: ((String) -> (guesses: [String], completions: [String]))?
  @ObservationIgnored private lazy var checker: UITextChecker = {
    // Start indexing immutable bundled data while UIKit initializes.
    Task.detached(priority: .userInitiated) { _ = EnglishUsage.shared }
    let service = UITextChecker()
    // UIKit loads the completion dictionary asynchronously on first use.
    _ = service.completions(forPartialWordRange: NSRange(location: 0, length: 1), in: "x", language: Query.language)
    return service
  }()
  @ObservationIgnored private var vocabulary = KeyboardVocabulary()
  @ObservationIgnored private var saved = (text: "", terms: [String]())
  @ObservationIgnored private var dictationNames: [String] = []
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
    let prior = before.dropLast(word.count)
    guard !word.isEmpty || (after.isEmpty && prior.last == " ") else {
      return nil
    }
    guard word.count <= 24, prior.last.map({ $0.isWhitespace || "([“\"".contains($0) }) ?? true,
      word.first?.isLetter != false, word.dropFirst().allSatisfy({ $0.isLowercase || $0 == "’" || $0 == "'" })
    else {
      return nil
    }
    let straightQuotes = proxy.smartQuotesType == .no || proxy.keyboardType == .asciiCapable
    return Input(
      document: proxy.documentIdentifier,
      word: word,
      context: String(prior.suffix(192)),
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
      choices = EnglishUsage.shared.nextWords(after: current.context).map(current.formatted)
      return
    }
    suggest(current, terms: terms())
  }
}

extension KeyboardSuggestions {
  private func suggest(_ current: Input, terms: @autoclosure () -> [String]) {
    let word = current.word
    let key = word.lowercased()
    let result = spellingOverride?(word)
    let query = Query(word, after: current.context)
    var completions = result?.completions ?? complete(query)
    let capitalized =
      (word.count == 1 || word.contains("'") || word.contains("’"))
      && word.first?.isLowercase == true && completions.first?.first?.isUppercase == true
      && completions.first?.lowercased() == query.word
    let saved = word.count > 1 || capitalized ? terms() : []
    let known = vocabulary.contains(key) || saved.contains { $0.caseInsensitiveCompare(word) == .orderedSame }
    let term = saved.first { term in
      word.count > 1 && term.count > word.count && term.lowercased().hasPrefix(key) && term.allSatisfy(\.isLetter)
    }
    let match = vocabulary.shortcut(key) ?? term
    let spelling =
      known || word.count == 1
      ? (guesses: [], misspelled: false)
      : result.map { override in
        (guesses: override.guesses, misspelled: !override.guesses.isEmpty)
      } ?? spellingGuesses(query, completions: completions)
    let guesses = spelling.guesses
    let name = vocabulary.completion(key)
    if known || match != nil || name != nil {
      correction = nil
    } else if capitalized {
      correction = completions.first.map(current.formatted)
    } else {
      let possessive = Self.namePossessive(for: word, guesses: guesses) { lower in
        spellingOverride?(lower).guesses ?? spellingGuesses(Query(lower, after: current.context)).guesses
      }
      correction =
        possessive.map(current.formatted)
        ?? correction(for: current, guesses: guesses, completions: completions, misspelled: spelling.misspelled)
    }
    if let next = extensionOfCorrection(for: current, completions: completions) {
      completions.insert(next, at: 0)
    }
    if correction == nil, match == nil, name == nil {
      completions = EnglishPredictions.diverseCompletions(completions)
    }
    if name == nil, match == nil, !known, word.first?.isUppercase == true || key.count >= 3,
      let recent = current.recentWord(where: { $0.hasPrefix(word) && $0.count > word.count })
    {
      completions.insert(recent, at: 0)
    }
    if let name { completions.insert(name, at: min(1, completions.count)) }
    choices = Self.ranked(current, preferred: correction ?? match, guesses: guesses, completions: completions)
  }

  /// When UIKit offers only distant continuations, also try completing
  /// the corrected spelling. A short transposition needs only its fix.
  private func extensionOfCorrection(for input: Input, completions: [String]) -> String? {
    let word = input.word
    let key = word.lowercased()
    guard let correction, !correction.hasPrefix(word), correction.count >= 3, correction.allSatisfy(\.isLetter),
      key.count > 3 || key.sorted() != correction.lowercased().sorted(),
      completions.first.map({ $0.count > key.count + 3 }) ?? true
    else {
      return nil
    }
    let extended = spellingOverride?(correction).completions ?? complete(Query(correction, after: input.context))
    return extended.first { $0.count > correction.count }
  }

  /// The checker can rank an apostrophe even for a valid unpunctuated
  /// spelling. Never turn its other guesses for valid words into corrections.
  private func spellingGuesses(_ query: Query, completions: [String] = []) -> (guesses: [String], misspelled: Bool) {
    let misspelled =
      checker.rangeOfMisspelledWord(
        in: query.text, range: query.range, startingAt: query.range.location, wrap: false, language: Query.language
      ) == query.range
    guard misspelled || Self.needsApostropheCheck(query.word, completions: completions) else {
      return ([], false)
    }
    let guesses = checker.guesses(forWordRange: query.range, in: query.text, language: Query.language) ?? []
    if misspelled {
      return (guesses, true)
    }
    let word = query.word.lowercased()
    guard let contraction = guesses.prefix(3).first(where: { Self.insertsApostrophe($0, into: word) }),
      query.word.first?.isUppercase != true || !contraction.hasSuffix("'s"),
      guesses.first == contraction || !completions.contains(where: { $0.lowercased() == word })
    else {
      return ([], false)
    }
    return ([contraction], false)
  }

  private func complete(_ query: Query) -> [String] {
    checker.completions(forPartialWordRange: query.range, in: query.text, language: Query.language) ?? []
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
    return proxy.documentContextBeforeInput?.hasSuffix(edit.original.context.suffix(12) + edit.replacement) == true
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
    if let guess = guesses.first, guess.lowercased() == key {
      return nil
    }
    if let contraction = guesses.first, Self.insertsApostrophe(contraction, into: key) {
      guard input.after.isEmpty else {
        return nil
      }
      let stem = String(input.word.prefix(contraction.prefix(while: \.isLetter).count))
      let options = spellingOverride?(stem).completions ?? complete(Query(stem, after: input.context))
      if Self.prefersContraction(contraction, over: key, options: options, misspelled: misspelled) {
        return input.formatted(contraction)
      }
      return nil
    }
    let normalized = key.replacingOccurrences(of: "’", with: "'")
    guard misspelled || normalized.contains("'") else {
      return nil
    }
    if let guess = guesses.first, Self.removesDuplicate(key, to: guess.lowercased()) {
      return input.formatted(guess)
    }
    if input.after.isEmpty, misspelled,
      let completion = EnglishPredictions.completion(key, after: input.context, from: completions)
    {
      return input.formatted(completion)
    }
    // Preserve explicit apostrophes and protect names from unrelated substitutions.
    if guesses.first?.first?.isUppercase != true, !normalized.contains("'"),
      let candidate = Self.systemCorrection(input, key: key, guesses: guesses, completions: completions)
    {
      return candidate
    }
    guard input.after.isEmpty else {
      return nil
    }
    return contextualCorrection(input, key: normalized, guesses: guesses, completions: completions).map(input.formatted)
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
      saved = ("", [])
      vocabulary = KeyboardVocabulary()
      dictationNames = []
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

  /// Read the live setting on each eligible key, but split and normalize it
  /// only when the user edits their list. Never cache the document text.
  func savedTerms(in store: SharedStore?) -> [String] {
    let text = store?.keyTermsText ?? ""
    if saved.text != text { saved = (text, KeyTermList.parse(text)) }
    return saved.terms
  }

  /// Recheck the stamp in case the keyboard slept through a refresh. Keep
  /// user terms live so an edit in Words applies to the very next press.
  func dictationKeyTerms(in store: SharedStore) -> [String] {
    guard let date = store.lexiconRefreshedAt else {
      return store.dictationKeyTerms(including: store.dictationLexicon.names)
    }
    if date != lexiconDate { loadVocabulary(store) }
    return store.dictationKeyTerms(including: dictationNames)
  }

  private func loadVocabulary(_ store: SharedStore) {
    guard let date = store.lexiconRefreshedAt, date != lexiconDate else {
      return
    }
    let entries = store.lexiconEntries
    vocabulary = KeyboardVocabulary(entries)
    dictationNames = DictationLexicon(entries).names
    lexiconDate = date
  }
}
