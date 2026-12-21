@testable import BlurtiOSCore

/// A visible keyboard with a fake document and isolated preferences.
@MainActor
struct KeyboardRig {
  let model: KeyboardModel
  let proxy = FakeProxy()

  init(store: SharedStore) {
    model = KeyboardModel(store: store)
    model.proxyOverride = proxy
    model.hasFullAccess = true
    model.appeared()
  }
}
