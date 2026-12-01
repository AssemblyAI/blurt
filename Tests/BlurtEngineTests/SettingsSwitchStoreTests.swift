import Foundation
import Testing

@testable import BlurtEngine

/// The Settings switches the engine reads back: each store is read-only, so what
/// it has to agree with is the slot its toggle writes through `@AppStorage` —
/// which is what these seed, rather than a setter no production code calls.
@Suite("Settings switch stores")
struct SettingsSwitchStoreTests {
  /// One switch's store, opened over a given defaults suite.
  enum Switch: CaseIterable, Sendable {
    case developerMode
    case enhancedTranscripts
    case mediaPause
    case escapeCancel

    /// The slot the Settings toggle writes.
    var key: String {
      switch self {
      case .developerMode:
        DeveloperModeStore.defaultsKey

      case .enhancedTranscripts:
        EnhancedTranscriptsStore.defaultsKey

      case .mediaPause:
        MediaPauseStore.defaultsKey

      case .escapeCancel:
        EscapeCancelStore.defaultsKey
      }
    }

    /// What an unset slot reads as. The cleanup rewrite is the product's default
    /// behavior, so its unset key must read as enabled; every other switch is off
    /// until turned on.
    var unset: Bool { self == .enhancedTranscripts }

    /// One store over `defaults`, read as often as the test asks — the same
    /// instance each time, so a test can tell reading through from a snapshot.
    func store(over defaults: UserDefaults) -> () -> Bool {
      switch self {
      case .developerMode:
        let store = DeveloperModeStore(defaults: defaults)
        return { store.isEnabled }

      case .enhancedTranscripts:
        let store = EnhancedTranscriptsStore(defaults: defaults)
        return { store.isEnabled }

      case .mediaPause:
        let store = MediaPauseStore(defaults: defaults)
        return { store.isEnabled }

      case .escapeCancel:
        let store = EscapeCancelStore(defaults: defaults)
        return { store.isEnabled }
      }
    }
  }

  @Test("an unset switch reads as its default", arguments: Switch.allCases)
  func unsetReadsAsDefault(_ switchStore: Switch) {
    #expect(switchStore.store(over: freshDefaults())() == switchStore.unset)
  }

  /// Same instance across both writes: the store reads through to `defaults` on
  /// every access rather than snapshotting at init, so a Settings change lands
  /// without a rebuild — the transcriber, the pause controller and the key router
  /// pick it up on the very next dictation.
  @Test("reads back the switch the Settings toggle writes", arguments: Switch.allCases)
  func readsBackTheToggledSlot(_ switchStore: Switch) {
    let defaults = freshDefaults()
    let isEnabled = switchStore.store(over: defaults)
    defaults.set(!switchStore.unset, forKey: switchStore.key)
    #expect(isEnabled() == !switchStore.unset)
    defaults.set(switchStore.unset, forKey: switchStore.key)
    #expect(isEnabled() == switchStore.unset)
  }

  @Test("developer mode doesn't turn it on, or off", arguments: [Switch.mediaPause, .escapeCancel])
  func independentOfDeveloperMode(_ switchStore: Switch) {
    let defaults = freshDefaults()
    let isEnabled = switchStore.store(over: defaults)
    defaults.set(true, forKey: DeveloperModeStore.defaultsKey)
    #expect(!isEnabled())
    defaults.set(true, forKey: switchStore.key)
    defaults.set(false, forKey: DeveloperModeStore.defaultsKey)
    #expect(isEnabled())
  }
}
