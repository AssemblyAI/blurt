import BlurtiOSCore
import SwiftUI

/// The same return hint and session control on both sides of first-run setup.
struct SessionControl: View {
  let coordinator: DictationCoordinator
  let status: HomeStatus

  var body: some View {
    if coordinator.startedFromKeyboard, status.isOn {
      ReturnToApp(coordinator: coordinator)
    }
    Toggle(status.label, isOn: session)
      .accessibilityLabel("Dictation session")
      .disabled(!status.isOn && !status.isSetUp)
  }

  /// The switch is the session, which is the listening window as its record
  /// says it (opening, open or paused): on opens it (with its key, consent
  /// and microphone gates), off closes it and keeps it closed until the user
  /// asks again (`SessionAutoStart`).
  private var session: Binding<Bool> {
    Binding(
      get: { status.isOn },
      set: { on in
        if on {
          Task { await coordinator.turnSessionOn() }
        } else {
          coordinator.turnSessionOff()
        }
      }
    )
  }
}
