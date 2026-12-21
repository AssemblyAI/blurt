import UIKit

extension KeyboardSuggestions {
  struct Input: Equatable {
    let document: UUID
    let word: String
    let context: String
    let after: String
    let straightQuotes: Bool
    let capitalization: UITextAutocapitalizationType

    private var capitalizesNextWord: Bool {
      if capitalization == .sentences, let last = context.last(where: { $0 != " " }) {
        return last.isNewline || ".!?".contains(last)
      }
      return capitalization == .words
    }

    /// Only search the already bounded context when ranking a suggestion.
    /// Cursor validation needs only the context and word themselves.
    func recentWord(where matches: (Substring) -> Bool) -> String? {
      guard let first = word.first?.lowercased() else {
        return nil
      }
      let recent: Substring? = context.split(separator: " ").last { token in
        token.first?.lowercased() == first && token.count >= 4 && token.allSatisfy(\.isLetter)
          && matches(token)
      }
      return recent.map(String.init)
    }

    func phraseCorrection(_ key: String, misspelled: Bool) -> String? {
      guard after.isEmpty, key.allSatisfy(\.isLetter) else {
        return nil
      }
      // A sentence-initial capital can come from the field. Elsewhere
      // leave capitalized names alone.
      if word.first?.isUppercase == true {
        guard misspelled, capitalization == .sentences, context.isEmpty || capitalizesNextWord else {
          return nil
        }
        return EnglishPhrases.split(key).map(formatted)
      }
      return EnglishPhrases.neighbor(key, after: context, misspelled: misspelled)
        ?? (misspelled ? EnglishPhrases.split(key) : nil)
    }

    /// Keep capitalization and completion distinct from spelling decisions.
    func accepts(
      _ candidate: String, misspelled: Bool, model: NextWordCPU?, prediction: NextWordCPU.Prediction?
    ) -> Bool {
      if candidate.lowercased().hasPrefix(word.lowercased()) {
        return true
      }
      guard let model else {
        return false
      }
      let score = model.editScore(
        after: context, typed: word, proposed: candidate, following: "", prediction: prediction
      )
      return EditVerifier.accepts(score, misspelled: misspelled, candidate: candidate, word: word)
    }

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
      let initialCapital = word.first?.isUppercase ?? capitalizesNextWord
      return initialCapital ? text.prefix(1).uppercased() + text.dropFirst() : text
    }
  }

  /// Keep just one immediately preceding Space commit. A pasted phrase or
  /// a suggestion tap cannot grant permission to rewrite an earlier word.
  struct Previous {
    let typed: Input
    let committed: String
    let alternative: String?

    func matches(_ current: Input) -> Bool {
      current.document == typed.document && current.after.isEmpty
        && current.context == (typed.context + committed + " ").suffix(192)
    }

    func revision(
      for current: Input, correction: String?, model: NextWordCPU
    ) -> (original: Input, replacement: String)? {
      guard current.word.first?.isLowercase == true else {
        return nil
      }
      let raw = typed.word.lowercased()
      let next = correction ?? current.word
      let boundary = EnglishPhrases.revise(typed: raw, committed: committed.lowercased(), next: current.word)
      let opening = typed.context.isEmpty && typed.word == committed
      let contraction = opening ? EnglishPhrases.contraction(raw, before: next) : nil
      let replacement: String
      if let boundary {
        let score = model.editScore(
          after: typed.context,
          typed: raw + " " + current.word,
          proposed: boundary,
          following: "",
          prediction: model.predict(typed.context)
        )
        guard score >= EditVerifier.boundaryThreshold else {
          return nil
        }
        replacement = boundary
      } else if next.count > 1, let candidate = contraction?.split(separator: " ").first.map(String.init) ?? alternative
      {
        let score = model.editScore(
          after: typed.context,
          typed: raw,
          proposed: candidate,
          following: next,
          prediction: model.predict(typed.context)
        )
        guard EditVerifier.accepts(score, misspelled: false, candidate: candidate, word: raw) else {
          return nil
        }
        replacement = candidate + " " + next
      } else {
        return nil
      }
      let original = Input(
        document: typed.document,
        word: committed + " " + current.word,
        context: typed.context,
        after: "",
        straightQuotes: current.straightQuotes,
        capitalization: current.capitalization
      )
      return (original, original.formatted(replacement))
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
      guard KeyboardSuggestions.permitsTyping(proxy), proxy.documentIdentifier == original.document,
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
