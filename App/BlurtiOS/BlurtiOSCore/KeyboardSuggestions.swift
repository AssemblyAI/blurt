import BlurtEngine
import Foundation
import Observation
import UIKit

/// On-device completions and corrections from the bundled word-piece model.
/// Never store text in the App Group or teach the system dictionary what the
/// user types.
@MainActor
@Observable
package final class KeyboardSuggestions {
  /// Keep the toolbar compact between words, even when there are no suggestions.
  private var typingDocument: UUID?
  package var isTyping: Bool { typingDocument != nil }

  package private(set) var choices: [String] = []
  package private(set) var correction: String?
  @ObservationIgnored var predictor: NextPiece?
  @ObservationIgnored private var vocabulary = KeyboardVocabulary()
  @ObservationIgnored private var saved = (text: "", terms: [String]())
  @ObservationIgnored private var dictationNames: [String] = []
  @ObservationIgnored private var lexiconDate: Date?
  @ObservationIgnored private var lexiconObserver: DarwinObserver?
  @ObservationIgnored private var input: Input?
  @ObservationIgnored private var edit: Edit?
  @ObservationIgnored private var previous: Previous?
  /// The earlier word and this one, when the correction rewrites both.
  @ObservationIgnored private var phrase: Input?
  @ObservationIgnored var rule = Rule()

  package var original: String? { (phrase ?? input)?.word }
  package var restoration: String? { edit?.kind == .restore ? edit?.original.word : nil }

  /// On focus, predict at a word boundary without arming a correction for
  /// text the host supplied or the user navigated back to.
  func offerNextWords(in proxy: any UITextDocumentProxy) {
    guard input == nil, let current = Self.current(proxy), current.word.isEmpty else {
      return
    }
    typingDocument = current.document
    input = current
    suggest(current, terms: [])
  }

  func typed(in proxy: any UITextDocumentProxy, terms: @autoclosure () -> [String]) {
    let document = proxy.documentIdentifier
    if typingDocument != document { typingDocument = document }
    if edit?.matches(proxy) == false { edit = nil }
    guard let current = Self.current(proxy) else {
      clearChoices()
      return
    }
    guard current != input else {
      return
    }
    if previous?.matches(current) == false { previous = nil }
    phrase = nil
    input = current
    suggest(current, terms: current.word.count > 1 || current.word == "i" ? terms() : [])
  }

  /// Between words, offer the three likeliest next words. Within a word, the
  /// model reads the typed letters and every reading competes on its score:
  /// another word, the same letters with a Space put in, or the Space before
  /// it moved by a letter. A listed word gives way only to a much likelier one.
  private func suggest(_ current: Input, terms: [String]) {
    correction = nil
    if current.word.isEmpty, current.context.isEmpty {
      // The English keyboard opens with the same three sentence starters
      // in both appearances, even in a field without auto-capitalization.
      choices = ["I", "The", "I'm"].map(current.formatted)
      return
    }
    guard let predictor else {
      choices = current.word.isEmpty ? [] : [current.word]
      return
    }
    let key = current.word.lowercased().replacingOccurrences(of: "’", with: "'")
    let before = predictor.read(current.context)
    let found = predictor.suggest(after: before, typed: key, keep: 6).filter { predictor.real[$0.word] != nil }
    let least = rule.show > 0 ? log(rule.show) : -.infinity
    if key.isEmpty {
      choices = found.filter { $0.score >= least }.prefix(3).map { Self.shown($0.word, for: current) }
      return
    }
    let term = terms.first { $0.caseInsensitiveCompare(current.word) == .orderedSame }
    let personal = [vocabulary.shortcut(key), vocabulary.completion(key)].compactMap(\.self)
    let name = current.word.first?.isUppercase == true && !current.context.isEmpty && !current.capitalizesNextWord
    let open = !(vocabulary.contains(key) || term != nil || !personal.isEmpty || name)
    let reading = Reading(of: key, after: before, among: found, by: predictor, rule: rule)
    if open, current.word == "i" {
      correction = "I"
    } else if open, key.count > 1 {
      correction = reading.correction.map { Self.shown($0, for: current) }
      if correction == nil, reading.listed {
        // A word the model knows only in lowercase still gets its capital.
        let written = Self.shown(key, for: current)
        if written != current.word, written.lowercased() == key { correction = written }
      }
    }
    if open, revise(current, key: key, listed: predictor.known.contains(key), single: reading.single) {
      return
    }
    // As on Apple's keyboard, what was typed stays quoted on the left.
    var ranked = [current.word]
    if let correction { ranked.append(correction) }
    let others = reading.alternatives(for: key, least: least).map { Self.shown($0, for: current) }
    for choice in personal + others where !ranked.contains(choice) { ranked.append(choice) }
    choices = Array(ranked.prefix(3))
  }

  /// A Space struck one letter early or late leaves two words to mend together.
  private func revise(_ current: Input, key: String, listed: Bool, single: Float?) -> Bool {
    guard let predictor, let previous, !listed, current.word.first?.isLowercase == true else {
      return false
    }
    let before = predictor.read(previous.typed.context)
    let kept =
      predictor.score(ofAll: [previous.committed.lowercased()], after: before, typed: true) + (single ?? -.infinity)
    let moved = previous.shifts(with: key)
      .filter { $0.allSatisfy(predictor.known.contains) }
      .map { (words: $0, score: predictor.score(ofAll: $0, after: before, typed: true)) }
      .max { $0.score < $1.score }
    guard let moved, moved.score > kept else {
      return false
    }
    let span = previous.span(with: current)
    phrase = span
    correction = span.formatted(moved.words.map { Self.shown($0, for: current) }.joined(separator: " "))
    choices = [span.word, correction].compactMap(\.self)
    return true
  }

  /// A real word left as typed is read again once the word after it is known:
  /// "went form the" becomes "went from the". Both words together, as they stand
  /// and with a neighbour in the first one's place, compete on the model's score.
  private func lookBack(_ current: Input, as word: String) -> String? {
    guard let predictor, let previous, let lead = rule.back, !current.word.isEmpty, current.after.isEmpty,
      previous.committed == previous.typed.word, previous.matches(current)
    else {
      return nil
    }
    let key = previous.committed.replacingOccurrences(of: "’", with: "'")
    guard key.count > 1, key == key.lowercased(), !vocabulary.contains(key) else {
      return nil
    }
    let before = predictor.read(previous.typed.context)
    let later = word.lowercased().replacingOccurrences(of: "’", with: "'").split(separator: " ").map(String.init)
    func total(_ candidate: String) -> Float {
      let written = Self.shown(candidate, for: previous.typed)
      return predictor.score(of: candidate, after: before, typed: key)
        + predictor.score(ofAll: later, after: predictor.read(previous.typed.context + written + " "), typed: true)
    }
    let kept = total(key)
    let best = predictor.neighbours(of: key)
      .prefix(rule.tried)
      .map { (word: $0, score: total($0)) }
      .max { $0.score < $1.score }
    guard let best, best.score > kept + (key.count <= 3 ? rule.short : lead) else {
      return nil
    }
    return Self.shown(best.word, for: previous.typed) + " " + word
  }

  /// Caps Lock can change while the same suggestions are on screen.
  /// Keep the user's partial word and saved terms in their original case.
  package func choices(capsLocked: Bool) -> [String] {
    capsLocked && input?.word.isEmpty == true ? choices.map { $0.uppercased() } : choices
  }

  @discardableResult
  package func choose(_ choice: String, in proxy: any UITextDocumentProxy, capsLocked: Bool = false) -> Bool {
    if choice == restoration {
      guard let edit, edit.matches(proxy) else {
        reset()
        return false
      }
      self.edit = nil
      clearChoices()
      replace(edit.replacement, with: choice, in: proxy)
      return true
    }
    guard choices(capsLocked: capsLocked).contains(choice), let input, input == Self.current(proxy) else {
      reset()
      return false
    }
    let source = phrase ?? input
    previous = nil
    replace(source.word, with: choice, in: proxy)
    clearChoices()
    if input.after.isEmpty {
      proxy.insertText(" ")
      edit = Edit(original: source, replacement: choice + " ", kind: .suggestion)
      typed(in: proxy, terms: [])
    }
    return true
  }

  package func correct(before separator: String, in proxy: any UITextDocumentProxy) {
    guard separator.count == 1, " .,!?:;".contains(separator) else {
      return
    }
    if edit?.kind == .suggestion, separator != " ", edit?.matches(proxy) == true {
      edit = nil
      proxy.deleteBackward()
      clearChoices()
      return
    }
    guard let input, input == Self.current(proxy) else {
      previous = nil
      return
    }
    if separator == " ", phrase == nil, let previous, let mended = lookBack(input, as: correction ?? input.word) {
      let span = previous.span(with: input)
      self.previous = nil
      replace(span.word, with: mended, in: proxy)
      edit = Edit(original: span, replacement: mended + separator, kind: .automatic)
      clearChoices()
      return
    }
    let source = phrase ?? input
    previous =
      separator == " " && phrase == nil && input.after.isEmpty && !input.word.isEmpty
      ? Previous(typed: input, committed: correction ?? input.word) : nil
    guard let correction else {
      return
    }
    replace(source.word, with: correction, in: proxy)
    edit = Edit(original: source, replacement: correction + separator, kind: .automatic)
    clearChoices()
  }

  private func replace(_ word: String, with choice: String, in proxy: any UITextDocumentProxy) {
    let shared = zip(word, choice).prefix(while: ==).count
    for _ in word.dropFirst(shared) { proxy.deleteBackward() }
    if choice.count > shared { proxy.insertText(String(choice.dropFirst(shared))) }
  }

  /// Deleting the separator offers the original spelling for a tap.
  /// Verify the full edit before deletion and its remaining span afterwards.
  package func willDelete(in proxy: any UITextDocumentProxy) {
    previous = nil
    edit = edit?.restoration(in: proxy)
  }

  package func didDelete() {
    // Space must not immediately re-correct a word the user just went back to.
    correction = nil
    if let restoration {
      choices = [restoration] + choices.filter { $0 != restoration }.prefix(2)
    }
  }

  func invalidateIfMoved(in proxy: (any UITextDocumentProxy)?) {
    guard let proxy else {
      reset()
      return
    }
    if let typingDocument, typingDocument != proxy.documentIdentifier {
      reset()
      return
    }
    if input != nil, input != Self.current(proxy) { clearChoices() }
    if edit?.matches(proxy) == false { edit = nil }
  }

  private func clearChoices() {
    input = nil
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
  /// Load the model before the first key. Reuse the hourly lexicon
  /// snapshot, including a first refresh that lands after the keyboard opens.
  func prepare(store: SharedStore?) {
    reset()
    if predictor == nil {
      Task { @MainActor [weak self] in
        let loaded = await Task.detached(priority: .userInitiated) { NextPiece.bundled }.value
        guard let self, predictor == nil else {
          return
        }
        predictor = loaded
        if let input, input.word.isEmpty { suggest(input, terms: []) }
      }
    }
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
