import Foundation

// The style picker's two records: the app's styles as the keyboard lists them,
// and the keyboard's pick on its way back (`StyleSync`).

nonisolated extension SharedStore {
  /// The app's styles and the active one, as last published (`StyleSync.publish`).
  /// Nil until an app has published, or without Full Access.
  package var styleMenu: StyleMenu? {
    get { read(StyleMenu.self, forKey: BlurtShared.Key.styleMenu) }
    nonmutating set {
      guard let newValue else {
        remove(forKey: BlurtShared.Key.styleMenu)
        return
      }
      write(newValue, forKey: BlurtShared.Key.styleMenu)
    }
  }

  /// A style the keyboard picked that the app has not applied yet; nil once it has.
  package var styleChoice: StyleChoice? {
    get { read(StyleChoice.self, forKey: BlurtShared.Key.styleChoice) }
    nonmutating set {
      guard let newValue else {
        remove(forKey: BlurtShared.Key.styleChoice)
        return
      }
      write(newValue, forKey: BlurtShared.Key.styleChoice)
    }
  }
}
