import Foundation

extension SharedStore {
  nonisolated private struct KeyboardHop: Codable {
    let url: URL
    let issued: Date
  }

  /// Any app can construct a blurt://start URL. Only the keyboard can
  /// nominate an automatic return, for this launch and this host alone.
  package func keyboardStartURL(reason: FailureReason?, host: String?, now: Date = Date()) -> URL {
    let url = BlurtShared.startURL(reason: reason, host: host)
    write(KeyboardHop(url: url, issued: now), forKey: BlurtShared.Key.keyboardHop)
    return url
  }

  @MainActor
  package func takeKeyboardHop(_ url: URL, now: Date) -> Bool {
    let key = BlurtShared.Key.keyboardHop
    guard let hop = read(KeyboardHop.self, forKey: key) else {
      return false
    }
    remove(forKey: key)
    return hop.url == url && (0...10).contains(now.timeIntervalSince(hop.issued))
  }
}
