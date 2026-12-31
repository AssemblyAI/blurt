// mutate-not-target: the shell around the model's background predictions; its 121 mutants would add about eight simulator hours a run.
import Foundation
import Observation
package import UIKit

/// On-device completions and corrections from the bundled word-piece model.
/// Never store text in the App Group or teach the system dictionary what the
/// user types.
@MainActor
@Observable
package final class KeyboardSuggestions {
  /// Keep the toolbar compact between words, even when there are no suggestions.
  private var typingDocument: UUID?
  package var isTyping: Bool { typingDocument != nil }
  private var repeatingDelete = false
  package var showsSlots: Bool { !choices.isEmpty || repeatingDelete || pending != nil }

  package private(set) var choices: [String] = []
  package private(set) var correction: String?
  @ObservationIgnored var predictor: NextPiece?
  /// Reads the model from the keyboard's bundle. A test host has none there.
  @ObservationIgnored var loadPredictor: @Sendable () -> NextPiece? = { NextPiece.bundled }
  @ObservationIgnored var vocabulary = KeyboardVocabulary() {
    didSet {
      // A name can arrive after its Space, even while a word merge is on screen.
      if let previous, vocabulary.contains(previous.typed.key) {
        self.previous =
          properNouns.phraseStarts.contains(previous.typed.key)
          ? Previous(typed: previous.typed, committed: previous.committed, allowMerge: false) : nil
      }
      refreshInput()
    }
  }
  @ObservationIgnored var saved = (text: "", terms: [String]())
  @ObservationIgnored var dictationNames: [String] = []
  @ObservationIgnored var lexiconDate: Date?
  @ObservationIgnored var hasLoadedLexicon = false
  @ObservationIgnored var lexiconObserver: DarwinObserver?
  @ObservationIgnored var vocabularyTask: Task<Void, Never>?
  @ObservationIgnored var input: Input?
  @ObservationIgnored private var edit: Edit?
  @ObservationIgnored var previous: Previous?
  @ObservationIgnored var savedSpelling: String?
  private(set) var pending: Task<Void, Never>?
  @ObservationIgnored var spaceTask: Task<Void, Never>?
  @ObservationIgnored var preparedSpace: (word: String, replacement: String?)?
  @ObservationIgnored var rejected: Set<String> = []
  @ObservationIgnored var deleted = false
  /// The earlier word and this one, when the correction rewrites both.
  @ObservationIgnored var phrase: Input?
  @ObservationIgnored var rule = Rule()

  package var original: String? { (phrase ?? input)?.word }
  package var restoration: String? { edit?.kind == .restore ? edit?.original.word : nil }
  var properNouns: KeyboardProperNouns { predictor?.properNouns ?? .empty }

  /// On focus, predict at a word boundary without arming a correction for
  /// text the host supplied or the user navigated back to.
  func offerNextWords(in proxy: any UITextDocumentProxy) {
    guard !repeatingDelete, input == nil, let current = Self.current(proxy), current.word.isEmpty else {
      return
    }
    typingDocument = current.document
    input = current
    suggest(current, background: true)
  }

  func typed(in proxy: any UITextDocumentProxy, terms: @autoclosure () -> [String], background: Bool = false) {
    if repeatingDelete { repeatingDelete = false }
    guard let document = proxy.safeDocumentIdentifier else {
      reset()
      return
    }
    if typingDocument != document {
      typingDocument = document
      rejected.removeAll()
    }
    if edit?.matches(proxy) == false { edit = nil }
    guard let current = Self.current(proxy) else {
      previous = nil
      clearChoices()
      return
    }
    guard current != input else {
      return
    }
    if previous?.matches(current) == false { previous = nil }
    input = current
    deleted = false
    savedSpelling =
      current.word.isEmpty ? nil : terms().first { $0.caseInsensitiveCompare(current.word) == .orderedSame }
    suggest(current, background: background)
  }

  /// Between words, offer the three likeliest next words. Within a word, the
  /// model reads the typed letters and every reading competes on its score:
  /// another word, the same letters with a Space put in, or the Space before
  /// it moved by a letter. A listed word gives way only to a much likelier one.
  private func suggest(_ current: Input, background: Bool = false) {
    cancelPrediction()
    phrase = nil
    correction = nil
    if current.word.isEmpty, current.context.isEmpty {
      // The English keyboard opens with the same three sentence starters
      // in both appearances, even in a field without auto-capitalization.
      choices = ["I", "The", "I'm"].map(current.formatted)
      return
    }
    guard let predictor else {
      if !current.word.isEmpty, canRevise(current), let shortcut = vocabulary.shortcut(current.key) {
        correction = shortcut
        choices = [current.word, shortcut]
      } else {
        choices = current.word.isEmpty ? [] : [current.word]
      }
      return
    }
    let request = Prediction(model: predictor, rule: rule, input: current, previous: previous)
    guard background else {
      display(request.evaluate(), for: current)
      return
    }
    // A tap on the quoted spelling must always keep exactly what's in the field.
    choices = current.word.isEmpty ? [] : [current.word]
    pending = Task { [weak self] in
      guard !Task.isCancelled else {
        return
      }
      let result = await request.predict()
      guard !Task.isCancelled, let self, input == current else {
        return
      }
      pending = nil
      display(result, for: current)
      if deleted { didDelete() }
    }
  }

  private func cancelPrediction() {
    pending?.cancel()
    pending = nil
    cancelSpace()
  }

  /// Proper-noun and contact capitalization remain eligible even when a word overlaps Contacts.
  func canCapitalize(_ current: Input) -> Bool {
    !deleted && !current.allCaps && savedSpelling == nil && !rejected.contains(current.key)
  }

  /// A protected spelling stays protected when the *next* word supplies more context.
  func canRevise(_ current: Input) -> Bool {
    canCapitalize(current) && !vocabulary.containsName(current.key)
  }

  private func display(_ result: Prediction.Result, for current: Input) {
    let least = rule.show > 0 ? log(rule.show) : -.infinity
    switch result {
    case .next(let words):
      choices = words.filter { $0.score >= least }.prefix(3).map { candidate in
        Self.shown(candidate.word, for: current, properNouns: properNouns)
      }
      return

    case let .word(key, reading, moved):
      let shortcut = vocabulary.shortcut(key)
      let personal = [savedSpelling, shortcut, vocabulary.completion(key)].compactMap(\.self)
      let open = canRevise(current)
      let canCap = canCapitalize(current)
      if open {
        correction = automaticCorrection(for: key, reading: reading, current: current, shortcut: shortcut)
      } else {
        correction = contactCapitalization(for: key, reading: reading, current: current)
      }
      if open, shortcut == nil, !moved.isEmpty, let previous {
        let span = previous.span(with: current)
        phrase = span
        let merged = moved.map { Self.shown($0, for: previous.typed, properNouns: properNouns) }.joined(separator: " ")
        correction = previous.typed.formatted(merged)
        choices = [span.word, correction].compactMap(\.self)
        return
      }
      if let previous, rejected.contains(previous.span(with: current).key) {
        if let proposed = correction, proposed.normalizedApostropheLowercased == key {
          correction = nil
        }
      } else if canCap, shortcut == nil, let previous,
        let pair = properPhrase(previous: previous, current: current, key: key, reading: reading)
      {
        phrase = pair.span
        correction = pair.formatted
        choices = [pair.span.word, pair.formatted]
        return
      }
      // As on Apple's keyboard, what was typed stays quoted on the left.
      var ranked = [current.word]
      if let correction { ranked.append(correction) }
      let others = reading.alternatives(for: key, least: least).map { word in
        Self.shown(word, for: current, properNouns: properNouns)
      }
      for choice in personal + others where !ranked.contains(choice) { ranked.append(choice) }
      choices = Array(ranked.prefix(3))
    }
  }
}

extension KeyboardSuggestions {
  /// Caps Lock can change while the same suggestions are on screen.
  /// After one capital we still need the key state to distinguish H from the start of HELLO.
  package func choices(capsLocked: Bool) -> [String] {
    guard capsLocked, let input, restoration == nil else {
      return choices
    }
    if input.word.isEmpty {
      return choices.map { $0.uppercased() }
    }
    guard input.word.count == 1, input.word.first?.isUppercase == true, phrase == nil else {
      return choices
    }
    let shortcut = vocabulary.shortcut(input.key)
    return choices.map { $0 == savedSpelling || $0 == shortcut ? $0 : $0.uppercased() }
  }

  @discardableResult
  package func choose(_ choice: String, in proxy: any UITextDocumentProxy, capsLocked: Bool = false) -> Bool {
    if choice == restoration {
      guard let edit, edit.matches(proxy) else {
        reset()
        return false
      }
      self.edit = nil
      rejected.insert(edit.original.key)
      clearChoices()
      replace(edit.replacement, with: choice, in: proxy)
      return true
    }
    guard choices(capsLocked: capsLocked).contains(choice), let input, input == Self.current(proxy) else {
      reset()
      return false
    }
    let source = phrase ?? input
    if choice == source.word, correction != nil {
      rejected.insert(source.key)
    }
    previous = nil
    replace(source.word, with: choice, in: proxy)
    clearChoices()
    if input.after.isEmpty {
      proxy.insertText(" ")
      edit = Edit(original: source, replacement: choice + " ", kind: .suggestion)
      typed(in: proxy, terms: [], background: true)
    }
    return true
  }

  /// Consumes a redundant Space immediately after a suggestion tap already inserted one.
  package func consumeSuggestionSpace(in proxy: any UITextDocumentProxy) -> Bool {
    guard edit?.kind == .suggestion, edit?.matches(proxy) == true else {
      return false
    }
    edit = nil
    return true
  }

  package func correct(before separator: String, in proxy: any UITextDocumentProxy) {
    guard separator.count == 1 else {
      return
    }
    if edit?.kind == .suggestion, ".,!?:;)]}-'’".contains(separator), edit?.matches(proxy) == true {
      edit = nil
      proxy.deleteBackward()
      clearChoices()
      return
    }
    guard " .,!?:;)]}-\"”/\n".contains(separator) else {
      return
    }
    guard let input, input == Self.current(proxy) else {
      previous = nil
      clearChoices()
      return
    }
    // The phone's word list can arrive between highlighting a correction and pressing Space.
    let canEdit = canRevise(input)
    let canApply = canEdit || allowsProtectedCorrection(for: input)
    let keepPhraseStart =
      separator == " " && phrase == nil && input.after.isEmpty && !input.word.isEmpty
      && properNouns.phraseStarts.contains(input.key)
    guard canApply else {
      previous = keepPhraseStart ? Previous(typed: input, committed: input.word, allowMerge: false) : nil
      return
    }
    // If Space beats the worker, finish just the last word before editing.
    // Never apply a delayed correction to text the host may already have sent.
    if pending != nil, !input.word.isEmpty {
      suggest(input)
    }
    if separator == " ", phrase == nil, let previous, let mended = replacement(for: input) {
      let span = previous.span(with: input)
      self.previous = nil
      replace(span.word, with: mended, in: proxy)
      edit = Edit(original: span, replacement: mended + separator, kind: .automatic)
      clearChoices()
      return
    }
    let source = phrase ?? input
    let inVocabulary = vocabulary.contains(input.key)
    previous =
      separator == " " && phrase == nil && input.after.isEmpty && !input.word.isEmpty
        && (!inVocabulary || keepPhraseStart)
      ? Previous(typed: input, committed: correction ?? input.word, allowMerge: !inVocabulary) : nil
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

  /// Deleting the separator offers the original spelling for a tap, or reverts
  /// immediately after a period or Return autocorrect (matching stock iOS).
  /// Returns true when the deletion and revert were already applied to `proxy`.
  @discardableResult
  package func willDelete(in proxy: any UITextDocumentProxy) -> Bool {
    previous = nil
    if let edit, edit.kind == .automatic, edit.matches(proxy),
      let separator = edit.replacement.last, separator == "." || separator == "\n"
    {
      self.edit = nil
      rejected.insert(edit.original.key)
      clearChoices()
      replace(edit.replacement, with: edit.original.word, in: proxy)
      return true
    }
    edit = edit?.restoration(in: proxy)
    return false
  }

  package func didDelete() {
    // Space must not immediately re-correct a word the user just went back to.
    deleted = true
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
    if let typingDocument, typingDocument != proxy.safeDocumentIdentifier {
      reset()
      return
    }
    if input != nil, input != Self.current(proxy) {
      previous = nil
      clearChoices()
    }
    if edit?.matches(proxy) == false { edit = nil }
  }

  private func clearChoices() {
    cancelPrediction()
    input = nil
    savedSpelling = nil
    deleted = false
    phrase = nil
    if !choices.isEmpty { choices = [] }
    correction = nil
  }

  /// The first letters may already be on screen when the model or word list arrives.
  func refreshInput() {
    if let input, restoration == nil { suggest(input, background: true) }
  }

  package func reset(forRepeatedDelete: Bool = false) {
    repeatingDelete = forRepeatedDelete && showsSlots
    if !forRepeatedDelete {
      typingDocument = nil
      rejected.removeAll()
    }
    previous = nil
    clearChoices()
    edit = nil
  }
}
