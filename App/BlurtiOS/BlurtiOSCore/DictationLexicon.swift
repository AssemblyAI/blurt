import AssemblyAI
import BlurtEngine

/// Prepared once per lexicon refresh. Words shows the full count, but only
/// the first termCap distinct names can reach a request. Each typed term
/// that displaces a matching name also occupies a slot in that request.
package nonisolated struct DictationLexicon: Sendable {
  package let nameCount: Int
  package let names: [String]

  init(_ entries: [LexiconEntry]) {
    let contacts = entries.compactMap { $0.isName ? $0.documentText : nil }
    nameCount = contacts.count
    names = Array(KeyTermList.normalized(contacts).prefix(KeyTerms.termCap))
  }
}
