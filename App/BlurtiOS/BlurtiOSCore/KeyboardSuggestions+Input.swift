import UIKit

nonisolated extension String {
  /// Lowercase ASCII-apostrophe lookup key shared across model, proper-noun, and rejection tables.
  var normalizedApostropheLowercased: String {
    lowercased().replacing("’", with: "'")
  }
}

extension KeyboardSuggestions {
  nonisolated struct Input: Equatable {
    let document: UUID
    let word: String
    let context: String
    let after: String
    let straightQuotes: Bool
    let capitalization: UITextAutocapitalizationType

    var key: String { word.normalizedApostropheLowercased }

    /// A single capital can just be Shift at the start of a sentence.
    var allCaps: Bool { word.dropFirst().contains(where: \.isUppercase) }

    /// Whether the field would capitalize a word typed here.
    var capitalizesNextWord: Bool {
      if capitalization == .sentences, !context.isEmpty {
        return KeyboardAutoCase.startsSentence(before: context)
      }
      return capitalization == .words
    }

    /// Format before ranking so straight and curly variants share one slot.
    func formatted(_ candidate: String) -> String {
      let from = straightQuotes ? "’" : "'"
      let text =
        candidate.contains(from)
        ? candidate.replacing(from, with: straightQuotes ? "'" : "’") : candidate
      // Between words there is no typed letter to carry the field's case.
      if allCaps || capitalization == .allCharacters {
        return text.uppercased()
      }
      let initialCapital = word.first?.isUppercase ?? capitalizesNextWord
      return initialCapital ? text.prefix(1).uppercased() + text.dropFirst() : text
    }
  }

  /// Keep just one immediately preceding Space commit. A pasted phrase or
  /// a suggestion tap cannot grant permission to rewrite an earlier word.
  nonisolated struct Previous {
    let typed: Input
    let committed: String
    let allowMerge: Bool

    init(typed: Input, committed: String, allowMerge: Bool = true) {
      self.typed = typed
      self.committed = committed
      self.allowMerge = allowMerge
    }

    func matches(_ current: Input) -> Bool {
      current.document == typed.document && current.after.isEmpty
        && current.context == (typed.context + committed + " ").suffix(192)
    }

    /// The two words with the Space moved one letter either way, or removed altogether.
    func shifts(with word: String) -> [[String]] {
      let first = typed.word.lowercased()
      var found: [[String]] = []
      if first.count > 1, let moved = first.last { found.append([String(first.dropLast()), String(moved) + word]) }
      if word.count > 1, let moved = word.first { found.append([first + String(moved), String(word.dropFirst())]) }
      if !first.isEmpty, !word.isEmpty { found.append([first + word]) }
      return found
    }

    func span(with current: Input) -> Input {
      Input(
        document: typed.document,
        word: committed + " " + current.word,
        context: typed.context,
        after: "",
        straightQuotes: current.straightQuotes,
        capitalization: current.capitalization
      )
    }
  }

  /// Don't edit identifiers, passwords, a selection, or the middle of a word.
  static func permitsTyping(_ proxy: any UITextDocumentProxy) -> Bool {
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

  static func current(_ proxy: any UITextDocumentProxy) -> Input? {
    guard permitsTyping(proxy), let before = proxy.documentContextBeforeInput ?? (proxy.hasText ? nil : "") else {
      return nil
    }
    let after = String((proxy.documentContextAfterInput ?? "").prefix(12))
    guard after.first.map({ $0.isWhitespace || ".,!?:;)]".contains($0) }) ?? true else {
      return nil
    }
    let tail = before.reversed().prefix(25).prefix { ($0.isASCII && $0.isLetter) || $0 == "’" || $0 == "'" }
    let rawWord = String(tail.reversed())
    let word = String(rawWord.drop { $0 == "'" || $0 == "’" })
    let prior = before.dropLast(word.count)
    guard !word.isEmpty || (after.isEmpty && (!proxy.hasText || prior.last?.isWhitespace == true)) else {
      return nil
    }
    guard word.count <= 24, Self.isWordBoundary(prior),
      word.first?.isLetter != false,
      word.dropFirst().allSatisfy({ !$0.isUppercase }) || word.allSatisfy({ !$0.isLowercase })
    else {
      return nil
    }
    guard let document = proxy.safeDocumentIdentifier else {
      return nil
    }
    let straightQuotes = proxy.smartQuotesType == .no || proxy.keyboardType == .asciiCapable
    return Input(
      document: document,
      word: word,
      context: String(prior.suffix(192)),
      after: after,
      straightQuotes: straightQuotes,
      capitalization: proxy.autocapitalizationType ?? .sentences
    )
  }

  /// Accepts start of text, whitespace, opening punctuation/quotes/dashes, or a leading
  /// straight apostrophe that itself follows a word boundary (leaving e.g. `90's` alone).
  private static func isWordBoundary(_ prior: Substring) -> Bool {
    guard let last = prior.last else {
      return true
    }
    if last.isWhitespace || "([{\"“‘—–-".contains(last) {
      return true
    }
    if last == "'" || last == "’" {
      let beforeQuote = prior.dropLast()
      return beforeQuote.last.map { $0.isWhitespace || "([{\"“—–-".contains($0) } ?? true
    }
    return false
  }
}

extension KeyboardSuggestions {
  struct Edit {
    enum Kind {
      case suggestion
      case automatic
      case restore
    }

    let original: Input
    let replacement: String
    let kind: Kind

    func matches(_ proxy: any UITextDocumentProxy) -> Bool {
      guard KeyboardSuggestions.permitsTyping(proxy), proxy.safeDocumentIdentifier == original.document,
        String((proxy.documentContextAfterInput ?? "").prefix(12)) == original.after
      else {
        return false
      }
      return proxy.documentContextBeforeInput?.hasSuffix(original.context.suffix(12) + replacement) == true
    }

    func restoration(in proxy: any UITextDocumentProxy) -> Self? {
      guard kind == .automatic, matches(proxy) else {
        return nil
      }
      return Self(original: original, replacement: String(replacement.dropLast()), kind: .restore)
    }
  }
}
