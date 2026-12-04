public import Foundation

/// `blurt://dictate?style=<name or id>`: a dictation started from outside
/// Blurt — a shortcut in Raycast, Shortcuts, BetterTouchTool, a Stream Deck
/// button — in the style it names, as if a trigger key mapped to that style had
/// pressed. A second open ends it (`SelectionSpeechRouting.toggleDictation`).
///
/// It is how a user reaches more styles than there are trigger keys without
/// Blurt itself taking a key+modifier chord (a settled decision): the chord
/// lives in whatever tool the user already binds global shortcuts with.
///
/// `style` is matched against the user's styles by id (`StyleProfile.id`),
/// then by name, ignoring case and surrounding spaces; `default`, unless a
/// style of the user's is named that, names the base styling (`StyleProfileStore.defaultStyleID`). Left out (or empty), the
/// dictation takes the main window's selection, as a key with no style does.
/// A style that matches none is refused rather than dictated in some other
/// style.
public struct DictationLink: Sendable, Equatable {
  /// Why a link Blurt was asked to open can't start a dictation.
  public enum Failure: Error, Sendable, Equatable {
    /// A `blurt://` link, but not a dictation one (`blurt://read`, say).
    case notADictationLink
    /// `style` names none of the user's styles.
    case unknownStyle(String)
  }

  /// The link's scheme — the iPhone app registers the same one.
  static let scheme = "blurt"
  /// The link's host: `blurt://dictate`.
  static let host = "dictate"
  /// The query item naming the style.
  static let styleItem = "style"

  /// How recently Blurt must have come to the front for a link's open to
  /// count as what brought it there (`tookFocus`).
  static let focusWindow = Duration.seconds(1)

  /// The style id to dictate in (`PressStyle.Source.style`), or nil for the
  /// main window's selection.
  public let styleID: String?

  /// Whether opening the link is what brought Blurt to the front:
  /// LaunchServices activates the app a link opens unless its opener asks it
  /// not to (`open -g`), and a dictation pastes into the app in front at its
  /// press. When it did, the host hands focus back to the app the user was in
  /// before it presses. `activeFor`: how long Blurt has been the active app,
  /// nil while it isn't.
  public static func tookFocus(activeFor: Duration?) -> Bool {
    guard let activeFor else {
      return false
    }
    return activeFor < focusWindow
  }

  /// Whether `url` is one of Blurt's links at all, as opposed to a file opened
  /// in Blurt: what a host routes on before `resolve`.
  public static func isLink(_ url: URL) -> Bool {
    url.scheme?.lowercased() == scheme
  }

  /// The dictation `url` asks for, its style matched against `profiles`.
  public static func resolve(_ url: URL, profiles: [StyleProfile]) -> Result<Self, Failure> {
    guard isLink(url), url.host()?.lowercased() == host else {
      return .failure(.notADictationLink)
    }
    let items = URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems ?? []
    let asked = items.first { $0.name.lowercased() == styleItem }?.value ?? ""
    let wanted = asked.trimmingCharacters(in: .whitespacesAndNewlines)
    guard !wanted.isEmpty else {
      return .success(Self(styleID: nil))
    }
    if let id = UUID(uuidString: wanted), let profile = profiles.first(where: { $0.id == id }) {
      return .success(Self(styleID: profile.id.uuidString))
    }
    // A style of the user's own named "Default" wins over the base styling.
    let folded = wanted.lowercased()
    let named = profiles.first { profile in
      profile.name.trimmingCharacters(in: .whitespacesAndNewlines).lowercased() == folded
    }
    if let named {
      return .success(Self(styleID: named.id.uuidString))
    }
    if folded == StyleProfileStore.defaultStyleID {
      return .success(Self(styleID: StyleProfileStore.defaultStyleID))
    }
    return .failure(.unknownStyle(wanted))
  }
}
