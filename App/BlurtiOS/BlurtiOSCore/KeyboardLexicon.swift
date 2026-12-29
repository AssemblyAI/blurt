import Foundation
import UIKit

// MARK: - The phone's word list, handed to the app

enum KeyboardLexicon {
  /// `@unchecked Sendable` by confinement: UIKit passes an immutable
  /// `UILexicon` on an XPC queue and we read its entries once on `@MainActor`.
  nonisolated private struct LexiconHandoff: @unchecked Sendable {
    let lexicon: UILexicon

    init(_ lexicon: UILexicon) { self.lexicon = lexicon }
  }

  /// Hands the word list to the app: written to the App Group, stamped, and
  /// signalled, so the next dictation spells the names right. Static over the
  /// store, so a reply that lands after the keyboard closed still delivers.
  nonisolated static func handOver(_ entries: [LexiconEntry], to store: SharedStore) {
    store.write(entries, forKey: BlurtShared.Key.lexicon)
    store.lexiconRefreshedAt = Date()
    store.post(BlurtShared.Signal.lexicon)
  }

  /// The phone's own word list — contact names and text replacements — for
  /// typing shortcuts (available without Full Access) and, when Full Access is
  /// granted, handed to the app over the App Group so dictation spells names right.
  @MainActor
  static func request(
    from controller: UIInputViewController?,
    store: SharedStore?,
    into suggestions: KeyboardSuggestions? = nil
  ) {
    let shouldPersist =
      store.map { shared in
        Date().timeIntervalSince(shared.lexiconRefreshedAt ?? .distantPast) > KeyboardModel.lexiconRefreshInterval
      } ?? false
    let needsInMemory = suggestions.map { $0.lexiconDate == nil && !$0.hasLoadedLexicon } ?? false
    guard shouldPersist || needsInMemory else {
      return
    }
    // UIKit calls back on an XPC queue, not the main thread (a main-actor
    // closure here traps), while the lexicon's entries are main-actor in
    // Swift's eyes. So: take the callback anywhere, hand the immutable lexicon
    // over, and read it on the main actor.
    controller?.requestSupplementaryLexicon { @Sendable [store, weak suggestions] lexicon in
      let handoff = LexiconHandoff(lexicon)
      Task { @MainActor in
        let entries = handoff.lexicon.entries.map { entry in
          LexiconEntry(userInput: entry.userInput, documentText: entry.documentText)
        }
        suggestions?.hasLoadedLexicon = true
        suggestions?.applyLexicon(entries)
        if shouldPersist, let store {
          Task.detached(priority: .utility) {
            Self.handOver(entries, to: store)
          }
        }
      }
    }
  }
}
