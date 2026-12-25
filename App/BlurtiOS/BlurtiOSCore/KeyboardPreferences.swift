import BlurtEngine
package import Foundation

package nonisolated struct KeyboardPreferences: Codable, Equatable, Sendable {
  package static let key = "keyboardPreferences"
  let profiles: [StyleProfile]
  let shortcuts: [TextShortcut]
  let mode: String?
  let script: String

  package init(defaults: UserDefaults) {
    profiles = StyleProfileStore(defaults: defaults).profiles
    shortcuts = TextShortcutStore(defaults: defaults).shortcuts
    mode = RewriteModeStore(defaults: defaults).enabledMode?.rawValue
    script = OutputScriptStore(defaults: defaults).script.rawValue
  }

  func style(id: String) -> PressStyle {
    let profile = StyleProfileStore.active(in: profiles, id: id)
    return PressStyle(
      profile: profile,
      rewrite: mode.map(RewriteMode.fromPersisted),
      script: OutputScript.fromPersisted(script)
    )
  }
}
