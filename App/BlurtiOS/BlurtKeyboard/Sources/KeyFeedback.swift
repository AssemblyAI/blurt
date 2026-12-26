import AudioToolbox
import BlurtiOSCore
import Dispatch
import UIKit

/// A key's sound and tap. Neither may hold up typing: the sound is started off
/// the main thread, and the haptic engine is warmed up before it is needed.
@MainActor
final class KeyFeedback {
  private static let sounds = DispatchQueue(label: "com.assemblyai.blurt.iphone.key-sounds", qos: .userInteractive)

  private let model: BlurtiOSCore.KeyboardModel
  private lazy var haptic = UIImpactFeedbackGenerator(style: .light)
  private lazy var selectionHaptic = UISelectionFeedbackGenerator()

  /// iOS plays no haptics from a keyboard without Full Access, so don't ask for any.
  private var playsHaptics: Bool { model.hasFullAccess && model.store.hapticFeedback }

  init(model: BlurtiOSCore.KeyboardModel) {
    self.model = model
  }

  /// Warm the haptic engine so the first key doesn't pay for starting it.
  func prepare() {
    if playsHaptics {
      haptic.prepare()
      selectionHaptic.prepare()
    }
  }

  func play(_ click: KeyClick) {
    if model.hasFullAccess {
      let sound = click.soundID
      Self.sounds.async { AudioServicesPlaySystemSound(sound) }
    } else {
      UIDevice.current.playInputClick()
    }
    tap()
  }

  func tap() {
    guard playsHaptics else {
      return
    }
    haptic.impactOccurred()
    // The engine idles again within seconds. Keep it warm for the next key.
    haptic.prepare()
  }

  func select() {
    guard playsHaptics else {
      return
    }
    selectionHaptic.selectionChanged()
    selectionHaptic.prepare()
  }
}
