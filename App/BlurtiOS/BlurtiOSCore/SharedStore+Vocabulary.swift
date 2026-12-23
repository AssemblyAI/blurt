import BlurtEngine
package import Foundation

nonisolated extension SharedStore {
  package static let keyTermsKey = KeyTermsStore.defaultsKey

  var lexiconEntries: [LexiconEntry] {
    read([LexiconEntry].self, forKey: BlurtShared.Key.lexicon) ?? []
  }

  package var dictationLexicon: DictationLexicon {
    DictationLexicon(lexiconEntries)
  }

  var keyTermsText: String { unsafe defaults.string(forKey: Self.keyTermsKey) ?? "" }

  /// The user's own key terms — names and jargon the request should spell
  /// right — under the engine's own key (`KeyTermsStore.defaultsKey`,
  /// `BlurtKeyTerms`, comma-separated) but in the App Group, so the keyboard
  /// can read the app’s latest terms on each press.
  package var keyTerms: [String] {
    get { KeyTermList.parse(keyTermsText) }
    nonmutating set { unsafe defaults.set(KeyTermList.join(newValue), forKey: Self.keyTermsKey) }
  }

  /// When the keyboard last copied the phone's word list into the App Group.
  package var lexiconRefreshedAt: Date? {
    get { unsafe defaults.object(forKey: BlurtShared.Key.lexiconRefreshedAt) as? Date }
    nonmutating set { unsafe defaults.set(newValue, forKey: BlurtShared.Key.lexiconRefreshedAt) }
  }

  /// Typed terms take priority. Keep names containing commas intact.
  package func dictationKeyTerms(including names: [String]) -> [String] {
    KeyTermList.normalized(keyTerms + names)
  }

  /// Fires a Darwin notification, under this store's prefix. Carries nothing:
  /// the receiver reads the payload back out of these defaults.
  package func post(_ signal: String) {
    let name = CFNotificationName((signalPrefix + signal) as CFString)
    CFNotificationCenterPostNotification(CFNotificationCenterGetDarwinNotifyCenter(), name, nil, nil, true)
  }

  /// Listens for a Darwin notification this store's `post` sends — under the
  /// same prefix, so a scratch store hears only its own. The handler runs on
  /// whichever thread the system delivers on (`DarwinObserver`).
  package func observe(_ signal: String, handler: @escaping @Sendable () -> Void) -> DarwinObserver {
    DarwinObserver(name: signalPrefix + signal, handler: handler)
  }
}
