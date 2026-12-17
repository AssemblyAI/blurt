import BlurtDesign
import SwiftUI

struct ReturnToApp: View {
  let coordinator: DictationCoordinator
  @Environment(\.openURL)
  private var openURL

  var body: some View {
    if let host = coordinator.manualReturnHost {
      let destination = ReturnDestination(host: host)
      Button(destination.title, systemImage: "arrow.uturn.backward") {
        // A declined link leaves the system back-link instructions in
        // place. Don't schedule another automatic return.
        coordinator.manualReturnHost = nil
        if let url = destination.url {
          openURL(url)
        } else {
          _ = coordinator.hostReturner(host)
        }
      }
    } else {
      Label("Tap the app name at the top left to return to your text.", systemImage: "arrow.up.left")
        .labelStyle(.wrapping)
    }
  }
}
