import BlurtEngine
import BlurtiOSCore

// MARK: - The home card's error
//
// A failed dictation's sentence on the home card, for a while or until the
// window's state changes.

extension DictationCoordinator {
  /// A failed dictation, said on the home card for `HomeStatus.errorDwell`.
  func note(_ overlay: OverlayUIState) {
    guard case .error(let message, _) = overlay else {
      return
    }
    error = message
    errorDwell?.cancel()
    errorDwell = Task { [weak self] in
      try? await Task.sleep(for: .seconds(HomeStatus.errorDwell))
      guard !Task.isCancelled else {
        return
      }
      self?.error = nil
    }
  }

  /// The window's state changed: a headline about a failure never outlives
  /// the session it happened in.
  func clearError() {
    errorDwell?.cancel()
    errorDwell = nil
    error = nil
  }
}
