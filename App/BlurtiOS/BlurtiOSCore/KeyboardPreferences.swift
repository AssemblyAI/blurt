import BlurtEngine
import Foundation

package nonisolated struct KeyboardPreferences: Codable, Sendable {
  package static let key = "keyboardPreferences"
  let profiles: [StyleProfile]
  let shortcuts: [TextShortcut]
  let mode: String?
  let script: String

  package init(defaults: UserDefaults) {
    profiles = StyleProfileStore(defaults: defaults).profiles
    shortcuts = TextShortcutStore(defaults: defaults).shortcuts
    mode =
      SettingSwitch(.enhancedTranscripts, defaults: defaults).isEnabled
      ? RewriteModeStore(defaults: defaults).mode.rawValue : nil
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
