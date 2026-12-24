import BlurtEngine
import BlurtiOSCore
import Foundation

/// Owned by one press. Delegates to the keyboard's shared, pre-warmed WebKit host
/// so taps skip WebContent process cold-start while keeping the mic tap-gated.
final class KeyboardWebRecorder: KeyboardRecorder {
  private let id = UUID()
  private weak var host: KeyboardWebHost?
  private let soundPack: SoundPack

  init(host: KeyboardWebHost, soundPack: SoundPack) {
    self.host = host
    self.soundPack = soundPack
  }

  func start(_ receive: @escaping @MainActor (Data, Double) -> Void, failed: @escaping @MainActor () -> Void) {
    guard let host else {
      failed()
      return
    }
    host.startSession(id: id, soundPack: soundPack, receive: receive, failed: failed)
  }

  func stop() {
    host?.stopSession(id: id)
  }
}
