import BlurtEngine
import SwiftUI

/// A key's name drawn as a keycap — a small raised key, as shortcut hints are
/// drawn — so it reads as a key to press on the keyboard, not a control to
/// click. It stays as it is while the key is down.
struct KeyCap: View {
  let key: TriggerKey

  var body: some View {
    let cap = RoundedRectangle(cornerRadius: 5, style: .continuous)
    HStack(spacing: 5) {
      Image(systemName: KeysSettingsTab.symbol(for: key))
        .imageScale(.small)
        .accessibilityHidden(true)
      Text(key.spokenName)
    }
    .font(.callout)
    .fixedSize()
    .padding(.horizontal, 8)
    .padding(.vertical, 3)
    .background {
      cap.fill(Color(nsColor: .textBackgroundColor).mix(with: .white, by: 0.10))
        .shadow(color: .black.opacity(0.18), radius: 0, y: 1)
    }
    .overlay(cap.strokeBorder(Color(nsColor: .separatorColor)))
  }
}

extension TriggerKeyChoice {
  /// The key legend and Sounds pane both distinguish dictation keys by style.
  func title(in profiles: [StyleProfile]) -> String {
    guard case .dictate(let style) = self, style != Self.mainWindowStyle else {
      return action.title
    }
    let name = StyleProfileStore.active(in: profiles, id: style)?.name ?? StyleProfileStore.defaultStyleName
    return "\(action.title): \(name)"
  }
}

extension TriggerKeyAction {
  /// The action's name — the Keys tab's pop-ups, the main window's key rows
  /// and the Sounds tab's subtitles, so an action reads the same in each.
  var title: String {
    switch self {
    case .off:
      "Off"

    case .dictate:
      "Dictate"

    case .readAloud:
      KeyActionName.readAloud

    case .ask:
      KeyActionName.ask

    case .rewrite:
      KeyActionName.rewrite

    case .compose:
      KeyActionName.compose

    case .command:
      KeyActionName.command
    }
  }

  /// The action's row icon — the main window's key rows and the Keys tab's
  /// action rows, so an action looks the same in both.
  var systemImage: String {
    switch self {
    case .readAloud:
      LibraryKind.readAloud.systemImage

    case .ask:
      LibraryKind.ask.systemImage

    case .rewrite:
      "pencil.line"

    case .compose:
      "square.and.pencil"

    case .command:
      "command"

    case .dictate, .off:
      "keyboard"
    }
  }
}
