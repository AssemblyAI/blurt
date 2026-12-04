import AppKit
import BlurtEngine
import Foundation
import os

extension AppCoordinator {
  private static let linkLogger = HostIdentity.current.logger("DictationLink")

  /// `blurt://dictate?style=…` (`DictationLink`): start a dictation in the
  /// style it names, as a trigger key mapped to that style would, or end the
  /// one recording. A style that matches none of the user's beeps rather than
  /// dictating in another.
  func openDictationLink(_ url: URL) {
    switch DictationLink.resolve(url, profiles: StyleProfileStore().profiles) {
    case .success(let link):
      linkFocus.returningFocus { [weak self] in
        self?.speechRouter?.toggleDictation(style: link.styleID)
      }

    case .failure(let failure):
      Self.linkLogger.error("ignored a link: \(String(describing: failure), privacy: .private)")
      NSSound.beep()
    }
  }
}
