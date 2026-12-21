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
  @ObservationIgnored var predictor: NextWordCPU?
  @ObservationIgnored private var prediction: NextWordCPU.Prediction?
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

  @ObservationIgnored private var previous: Previous?
  @ObservationIgnored private var phrase: Input?
  @ObservationIgnored private var canRevisit = false

  package var original: String? { (phrase ?? input)?.word }

  func typed(in proxy: any UITextDocumentProxy, terms: @autoclosure () -> [String]) {
    let document = proxy.hasText ? proxy.documentIdentifier : nil
    if typingDocument != document { typingDocument = document }
    if edit != nil, !matchesEdit(in: proxy) { edit = nil }
    guard let current = Self.current(proxy) else {
      previous = nil
      clearChoices()
      return
    }
    guard current != input else {
      return
    }
    // The preceding words stay fixed as letters are added or deleted.
    if input?.document != current.document || input?.context != current.context || !current.after.isEmpty {
      prediction = nil
    }
    if prediction == nil, current.after.isEmpty, !current.context.isEmpty, current.word.count != 1 {
      prediction = predictor?.predict(current.context)
    }
    if previous?.matches(current) == false { previous = nil }
    phrase = nil
    canRevisit = false
    input = current
    if current.word.isEmpty {
      correction = nil
      let usage = EnglishUsage.shared
      let words = prediction?.words.map(usage.display) ?? usage.nextWords(after: current.context)
      choices = words.map(current.formatted)
      return
    }
    suggest(current, terms: terms())
  }
}

extension KeyboardSuggestions {
  private struct Spelling {
    var guesses: [String] = []
    var misspelled = false
    var alternative: String?
  }

  private func suggest(_ current: Input, terms: @autoclosure () -> [String]) {
    let word = current.word
    let key = word.lowercased()
    let result = spellingOverride?(word)
    let query = Query(word, after: current.context)
    var completions = result?.completions ?? complete(query)
    let capitalized = query.shouldCapitalize(word, first: completions.first)
    let saved = word.count > 1 || capitalized ? terms() : []
    let known = vocabulary.contains(key) || saved.contains { $0.caseInsensitiveCompare(word) == .orderedSame }
    let term = saved.first { term in
      word.count > 1 && term.count > word.count && term.lowercased().hasPrefix(key) && term.allSatisfy(\.isLetter)
    }
    let match = vocabulary.shortcut(key) ?? term
    let name = vocabulary.completion(key)
    let protected = known || match != nil || name != nil
    let spelling =
      known || word.count == 1
      ? Spelling()
      : result.map { override in
        Spelling(guesses: override.guesses, misspelled: !override.guesses.isEmpty)
      } ?? spellingGuesses(query, completions: completions)
    var offer: String?
    if protected {
      correction = nil
    } else if capitalized {
      correction = completions.first.map(current.formatted)
    } else {
      offer = resolve(current, spelling: spelling, completions: completions)
    }
    if !protected, revise(current) {
      return
    }
    if let next = extensionOfCorrection(for: current, completions: completions) {
      completions.insert(next, at: 0)
    }
    if correction == nil, match == nil, name == nil {
      completions = EnglishPredictions.diverseCompletions(completions)
    }
    if !protected, word.first?.isUppercase == true || key.count >= 3,
      let recent = current.recentWord(where: { $0.hasPrefix(word) && $0.count > word.count })
    {
      completions.insert(recent, at: 0)
    }
    if let name { completions.insert(name, at: min(1, completions.count)) }
    choices = Self.ranked(
      current,
      preferred: correction ?? match ?? offer,
      guesses: spelling.guesses,
      completions: completions
    )
  }

  /// Leave a weaker alternative available to tap without accepting it on Space.
  private func resolve(_ current: Input, spelling: Spelling, completions: [String]) -> String? {
    let possessive = Self.namePossessive(for: current.word, guesses: spelling.guesses) { lower in
      spellingOverride?(lower).guesses ?? spellingGuesses(Query(lower, after: current.context)).guesses
    }
    var proposed =
      possessive.map(current.formatted)
      ?? correction(for: current, guesses: spelling.guesses, completions: completions, misspelled: spelling.misspelled)
    if spelling.misspelled {
      proposed = prediction?.preferred(current.word, guesses: spelling.guesses, replacing: proposed) ?? proposed
    }
    correction = nil
    let candidate = proposed ?? spelling.alternative
    if let candidate,
      possessive != nil
        || current.accepts(candidate, misspelled: spelling.misspelled, model: predictor, prediction: prediction)
    {
      correction = candidate
    } else if spelling.misspelled {
      correction = verifiedGuess(
        for: current, guesses: spelling.guesses, rejected: candidate, prediction: prediction
      )
    }
    return correction == nil ? candidate : nil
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

  private func revise(_ current: Input) -> Bool {
    canRevisit = current.after.isEmpty && current.word.allSatisfy(\.isLetter)
    guard canRevisit, let predictor,
      let revision = previous?.revision(for: current, correction: correction, model: predictor)
    else {
      return false
    }
    phrase = revision.original
    correction = revision.replacement
    choices = [revision.original.word, revision.replacement]
    return true
  }

  /// The checker can rank an apostrophe even for a valid unpunctuated
  /// spelling. Keep apostrophes ahead of ordinary spelling alternatives.
  private func spellingGuesses(_ query: Query, completions: [String] = []) -> Spelling {
    let misspelled =
      checker.rangeOfMisspelledWord(
        in: query.text, range: query.range, startingAt: query.range.location, wrap: false, language: Query.language
      ) == query.range
    guard
      misspelled || Self.needsApostropheCheck(query.word, completions: completions)
        || prediction?.hasNeighbor(of: query.word) == true
    else {
      return Spelling()
    }
    let guesses = checker.guesses(forWordRange: query.range, in: query.text, language: Query.language) ?? []
    if misspelled {
      return Spelling(guesses: guesses, misspelled: true)
    }
    let word = query.word.lowercased()
    guard let contraction = guesses.prefix(3).first(where: { Self.insertsApostrophe($0, into: word) }),
      query.word.first?.isUppercase != true || !contraction.hasSuffix("'s"),
      guesses.first == contraction || !completions.contains(where: { $0.lowercased() == word })
    else {
      let edit = guesses.first.flatMap { prediction?.alternative(to: query.word, guess: $0) }
      return Spelling(alternative: edit)
    }
    return Spelling(guesses: [contraction])
  }

  func complete(_ query: Query) -> [String] {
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
    previous = nil
    let original = phrase ?? input
    replace(original.word, with: choice, in: proxy)
    clearChoices()
    if input.after.isEmpty {
      proxy.insertText(" ")
      edit = Edit(original: original, replacement: choice + " ", suppliedSpace: true)
      typed(in: proxy, terms: [])
    }
    return true
  }

  package func correct(before separator: String, in proxy: any UITextDocumentProxy) {
    guard separator.count == 1, " .,!?:;".contains(separator) else {
      return
    }
    previous = nil
    if edit?.suppliedSpace == true, separator != " ", matchesEdit(in: proxy) {
      edit = nil
      proxy.deleteBackward()
      clearChoices()
      return
    }
    // A literal Space needs no extra host round trip. The next typed()
    // checks this tentative commit against the new document and text.
    guard let input, correction == nil || input == Self.current(proxy) else {
      return
    }
    let original = phrase ?? input
    if separator == " ", canRevisit, phrase == nil, (correction ?? input.word).allSatisfy(\.isLetter) {
      let alternative = correction == nil ? prediction?.deferredAlternative(input.word) : nil
      previous = Previous(typed: input, committed: correction ?? input.word, alternative: alternative)
    }
    guard let correction, separator == " " || !correction.hasPrefix(original.word) else {
      return
    }
    replace(original.word, with: correction, in: proxy)
    edit = Edit(original: original, replacement: correction + separator, suppliedSpace: false)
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
    previous = nil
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
    let current = input != nil || previous != nil ? Self.current(proxy) : nil
    if let previous, current.map(previous.matches) != true { self.previous = nil }
    if input != nil, input != current { clearChoices() }
    if edit != nil, !matchesEdit(in: proxy) { edit = nil }
  }

  private func clearChoices() {
    input = nil
    prediction = nil
    phrase = nil
    if !choices.isEmpty { choices = [] }
    correction = nil
  }

  package func reset() {
    typingDocument = nil
    previous = nil
    clearChoices()
    edit = nil
  }
}

extension KeyboardSuggestions {
  /// Start the dictionary before the first key. Reuse the hourly lexicon
  /// snapshot, including a first refresh that lands after the keyboard opens.
  package func prepare(store: SharedStore?) {
    reset()
    Task { @MainActor [weak self] in
      self?.predictor = await Task.detached(priority: .userInitiated) { NextWordCPU.bundled }.value
    }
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
