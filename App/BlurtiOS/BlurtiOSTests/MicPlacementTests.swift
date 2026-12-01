import Foundation
import Testing

@testable import BlurtiOSCore

@Suite("Mic placement: the user's choice, from the app to the keyboard")
struct MicPlacementTests {
  /// This test's own App Group: a fresh scratch suite each test.
  let store = SharedStore.scratch()

  @Test("the row until the user picks, and for anything this build can't read")
  func fallback() {
    #expect(store.micPlacement == .row)
    store.defaults.set("ceiling", forKey: BlurtShared.Key.micPlacement)
    #expect(store.micPlacement == .row)
  }

  @Test("a choice holds, as the raw string onboarding's and Settings' AppStorage bind")
  func roundTrip() {
    store.micPlacement = .bar
    #expect(store.micPlacement == .bar)
    #expect(store.defaults.string(forKey: BlurtShared.Key.micPlacement) == "bar")
    store.micPlacement = .row
    #expect(store.micPlacement == .row)
  }

  @Test("every placement has a name and a line for its tile")
  func copy() {
    for placement in MicPlacement.allCases {
      #expect(!placement.title.isEmpty)
      #expect(!placement.detail.isEmpty)
    }
    #expect(MicPlacement.allCases.map(\.id) == ["row", "bar"])
  }

  @Test("the keyboard reads the choice each time it appears")
  func keyboardFollows() {
    let model = KeyboardRig(store: store).model
    model.appeared()
    #expect(model.micPlacement == .row)
    model.disappeared()
    store.micPlacement = .bar
    model.appeared()
    #expect(model.micPlacement == .bar)
    model.disappeared()
  }
}
