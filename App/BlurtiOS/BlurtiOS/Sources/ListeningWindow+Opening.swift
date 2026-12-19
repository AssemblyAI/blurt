import BlurtiOSCore
import Foundation

extension ListeningWindow {
  /// Longer than a Bluetooth route change, shorter than the keyboard's lease.
  static let openTimeout: Duration = .seconds(5)

  /// A blocking platform call may ignore cancellation. Neither Stop nor the
  /// deadline can join it. Both outcomes go through the same inbox as a
  /// successful start, so only the first one for this generation can win.
  func openSource(_ generation: Machine.Generation) {
    sessionInterrupted = false
    openDeadline = Task { [clock, inbox] in
      try? await clock.sleep(for: Self.openTimeout)
      guard !Task.isCancelled else {
        return
      }
      inbox.yield(.startup(generation, .failure(ListeningSourceFailure.startTimedOut)))
    }
    if !draining { startMicrophone(generation) }
  }

  private func startMicrophone(_ generation: Machine.Generation) {
    opening = Task { [appState, audioSession, source, inbox] in
      do {
        try Task.checkCancellation()
        guard appState() != .background else { throw ListeningSourceFailure.backgroundStartRefused(code: 0) }
        do {
          try await audioSession.activate()
        } catch {
          throw ListeningSourceFailure.configureFailed(code: (error as NSError).code)
        }
        try Task.checkCancellation()
        guard appState() != .background else { throw ListeningSourceFailure.backgroundStartRefused(code: 0) }
        try await source.open()
        inbox.yield(.startup(generation, .success(())))
      } catch {
        inbox.yield(.startup(generation, .failure(error)))
      }
    }
  }

  /// Called on the loop only while this generation is still opening. Never
  /// arm a keeper, clear an error or return to a host for a late completion.
  func finishOpening(_ generation: Machine.Generation, result: Result<Void, any Error>) async {
    switch result {
    case .success:
      openDeadline?.cancel()
      openDeadline = nil
      opening = nil
      await takeIdleMode(generation)
      await handle(.opened(generation))

    case .failure(let error):
      lastError = CaptureFailure.sentence(for: error)
      Self.log.error("source open failed: \(error.localizedDescription, privacy: .public)")
      await handle(.openFailed(generation, CaptureFailure.reason(for: error)))
    }
  }

  /// An abandoned start still owns the microphone until it unwinds. Close it
  /// exactly once, then deactivate. A retry has its own deadline and waits
  /// here without queuing more audio work behind a stuck start.
  func abortOpening() {
    openDeadline?.cancel()
    openDeadline = nil
    guard let opening else {
      return
    }
    self.opening = nil
    opening.cancel()
    draining = true
    Task { [source, audioSession, inbox] in
      await opening.value
      await source.close()
      await Self.deactivate(audioSession)
      inbox.yield(.drained)
    }
  }

  func microphoneReleased() {
    draining = false
    if case .opening(let next) = machine.state { startMicrophone(next) }
  }
}
