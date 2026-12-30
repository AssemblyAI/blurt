import BlurtEngine
package import Foundation

/// Preferences and word lists shared by the app and keyboard.
package nonisolated enum BlurtShared {
  package nonisolated enum Key {
    /// Whether Blurt plays haptics (`SharedStore.hapticFeedback`).
    package static let hapticFeedback = "hapticFeedback"
    /// Whether iPhone Duo uses the split keyboard when unfolded (`SharedStore.duoSplitKeyboard`).
    package static let duoSplitKeyboard = "duoSplitKeyboard"
    package static let lexicon = "lexicon"
    package static let lexiconRefreshedAt = "lexiconRefreshedAt"
    /// The app's styles, as the keyboard lists them (`StyleMenu`).
    package static let styleMenu = "styleMenu"
    /// A style the keyboard picked, waiting for the app to make it active (`StyleChoice`).
    package static let styleChoice = "styleChoice"
  }

  /// Darwin notification names. Reverse-DNS so they can't collide with another
  /// app's on the same device.
  package nonisolated enum Signal {
    package static let lexicon = "com.assemblyai.blurt.iphone.lexicon"
    /// The app republished its styles (`StyleMenu`).
    package static let styles = "com.assemblyai.blurt.iphone.styles"
    /// The keyboard picked a style (`StyleChoice`).
    package static let styleChoice = "com.assemblyai.blurt.iphone.styleChoice"
  }

  /// Both targets declare the same App Group.
  package static let appGroup = "group.com.assemblyai.blurt.iphone"
  package static let logSubsystem = "com.assemblyai.blurt.iphone"
  package static let urlScheme = "blurt"
  package static let wordsURL = URL(string: "\(urlScheme)://words")
  package static let settingsURL = URL(string: "\(urlScheme)://settings")

  /// Configures `HostIdentity.current` once for both the iOS app and its
  /// keyboard extension so their Keychain service, defaults prefix, log
  /// subsystem and style limit never drift apart.
  package static func configureHostIdentity() {
    HostIdentity.configure(
      HostIdentity(
        productName: "Blurt",
        subsystem: logSubsystem,
        keychainService: "blurt-ios",
        defaultsPrefix: "Blurt",
        logDirectoryName: "Blurt",
        styleProfileLimit: 100
      )
    )
  }
}
