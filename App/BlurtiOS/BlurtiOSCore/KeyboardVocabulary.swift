import BlurtEngine
import Foundation

/// Index the phone's existing supplementary lexicon once per refresh.
/// Only offer a text replacement for its exact shortcut, never a prefix.
nonisolated struct KeyboardVocabulary: Sendable {
  private var names: [String: String] = [:]
  private var byPrefix: [String: [String]] = [:]
  private var shortcuts: [String: String] = [:]

  init(_ entries: [LexiconEntry] = []) {
    for entry in entries {
      let key = entry.userInput.lowercased()
      let value = entry.documentText
      guard !key.isEmpty, !value.isEmpty else { continue }
      if entry.isName {
        guard value.allSatisfy(\.isLetter), value.first?.isUppercase == true else { continue }
        if names[key] == nil { names[key] = value }
        byPrefix[String(key.prefix(3)), default: []].append(value)
      } else if value.last?.isWhitespace == false {
        shortcuts[key] = value
      }
    }
  }

  func contains(_ key: String) -> Bool { names[key] != nil || shortcuts[key] != nil }

  func containsName(_ key: String) -> Bool { names[key] != nil }

  func properName(_ key: String) -> String? { names[key] }

  func shortcut(_ key: String) -> String? { shortcuts[key] }

  func completion(_ key: String) -> String? {
    guard key.count >= 3 else {
      return nil
    }
    return byPrefix[String(key.prefix(3))]?.first { name in
      name.count > key.count && name.lowercased().hasPrefix(key)
    }
  }
}

extension KeyboardSuggestions {
  /// Load the model before the first key. Reuse the hourly lexicon
  /// snapshot, including a first refresh that lands after the keyboard opens.
  func prepare(store: SharedStore?) {
    reset()
    if predictor == nil {
      Task { @MainActor [weak self, load = loadPredictor] in
        let loaded = await Task.detached(priority: .userInitiated) { load() }.value
        guard let self, predictor == nil else {
          return
        }
        predictor = loaded
        refreshInput()
      }
    }
    lexiconObserver = nil
    vocabularyTask?.cancel()
    vocabularyTask = nil
    guard let store else {
      saved = ("", [])
      vocabulary = KeyboardVocabulary()
      dictationNames = []
      lexiconDate = nil
      hasLoadedLexicon = false
      return
    }
    lexiconObserver = store.observe(BlurtShared.Signal.lexicon) { [weak self] in
      Task { @MainActor in
        guard let self, self.lexiconObserver != nil else {
          return
        }
        self.loadVocabularyAsync(store)
      }
    }
    loadVocabularyAsync(store)
  }

  /// Apply entries delivered directly from UIKit's `requestSupplementaryLexicon`
  /// so text replacements and contact names work immediately, even without Full Access.
  func applyLexicon(_ entries: [LexiconEntry]) {
    vocabulary = KeyboardVocabulary(entries)
    dictationNames = DictationLexicon(entries).names
  }

  /// Read the live setting on each eligible key, but split and normalize it
  /// only when the user edits their list. Never cache the document text.
  func savedTerms(in store: SharedStore?) -> [String] {
    let text = store?.keyTermsText ?? ""
    if saved.text != text { saved = (text, KeyTermList.parse(text)) }
    return saved.terms
  }

  /// Start refreshing the lexicon off the main thread while capture warms up so
  /// the first-frame context build reads from memory instead of decoding JSON.
  func prepareVocabulary(in store: SharedStore) {
    loadVocabularyAsync(store)
  }

  /// Recheck the stamp in case the keyboard slept through a refresh. Keep
  /// user terms live so an edit in Words applies to the very next press.
  func dictationKeyTerms(in store: SharedStore) -> [String] {
    guard let date = store.lexiconRefreshedAt else {
      return store.dictationKeyTerms(including: store.dictationLexicon.names)
    }
    if date != lexiconDate { loadVocabularySync(store, date: date) }
    return store.dictationKeyTerms(including: dictationNames)
  }

  private func loadVocabularyAsync(_ store: SharedStore) {
    guard let date = store.lexiconRefreshedAt, date != lexiconDate else {
      return
    }
    vocabularyTask?.cancel()
    vocabularyTask = Task { @MainActor [weak self] in
      let loaded = await Task.detached(priority: .userInitiated) {
        let entries = store.lexiconEntries
        return (vocabulary: KeyboardVocabulary(entries), names: DictationLexicon(entries).names)
      }.value
      guard !Task.isCancelled, let self, lexiconObserver != nil, lexiconDate != date else {
        return
      }
      vocabulary = loaded.vocabulary
      dictationNames = loaded.names
      lexiconDate = date
    }
  }

  private func loadVocabularySync(_ store: SharedStore, date: Date) {
    vocabularyTask?.cancel()
    vocabularyTask = nil
    let entries = store.lexiconEntries
    vocabulary = KeyboardVocabulary(entries)
    dictationNames = DictationLexicon(entries).names
    lexiconDate = date
  }
}
