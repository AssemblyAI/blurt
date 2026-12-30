import Foundation

/// Tracks recordings cut off by a lock or app switch across `KeyboardViewController`
/// instances inside one extension process. UIKit tears down the old keyboard
/// controller and creates a new one when the phone unlocks; sharing this registry
/// lets the new controller cancel an earlier part still in flight or wait briefly
/// for it to land in the Library queue before delivering a resumed dictation.
@MainActor
package final class LeftRecordingRegistry {
  /// The shared registry used by the live keyboard extension. Unit tests use a
  /// fresh instance per `KeyboardModel` so parallel tests never see each other.
  package static let live = LeftRecordingRegistry()

  private var inFlight: [UUID: KeyboardRecording] = [:]
  private var cancelled: Set<UUID> = []
  private var waiters: [UUID: [UUID: CheckedContinuation<Void, Never>]] = [:]
  private let waitTimeout: Duration

  var count: Int { inFlight.count }
  var isEmpty: Bool { inFlight.isEmpty }

  package init(waitTimeout: Duration = .seconds(5)) {
    self.waitTimeout = waitTimeout
  }

  func register(_ recording: KeyboardRecording, for id: UUID) {
    cancelled.remove(id)
    inFlight[id] = recording
  }

  func isCancelled(_ id: UUID) -> Bool {
    cancelled.contains(id)
  }

  func hasPending(_ ids: [UUID]) -> Bool {
    ids.contains { inFlight[$0] != nil }
  }

  func finish(id: UUID) {
    inFlight[id] = nil
    cancelled.remove(id)
    resumeWaiters(for: id)
  }

  func cancel(id: UUID) {
    cancelled.insert(id)
    let recording = inFlight.removeValue(forKey: id)
    recording?.cancel()
    resumeWaiters(for: id)
  }

  /// Waits until every still-in-flight id finishes or `waitTimeout` elapses.
  /// Returns immediately when none of `ids` are in flight.
  func awaitPending(_ ids: [UUID]) async {
    let pending = ids.filter { inFlight[$0] != nil }
    guard !pending.isEmpty else {
      return
    }
    let timeout = waitTimeout
    let sleepTask = Task {
      try? await Task.sleep(for: timeout)
      for id in pending {
        resumeWaiters(for: id)
      }
    }
    defer { sleepTask.cancel() }
    for id in pending where inFlight[id] != nil {
      guard !Task.isCancelled else {
        return
      }
      let token = UUID()
      await withTaskCancellationHandler {
        await withCheckedContinuation { (continuation: CheckedContinuation<Void, Never>) in
          if inFlight[id] == nil || Task.isCancelled {
            continuation.resume()
          } else {
            waiters[id, default: [:]][token] = continuation
          }
        }
      } onCancel: {
        Task { @MainActor in
          self.waiters[id]?.removeValue(forKey: token)?.resume()
        }
      }
    }
  }

  private func resumeWaiters(for id: UUID) {
    guard let pending = waiters.removeValue(forKey: id) else {
      return
    }
    for continuation in pending.values {
      continuation.resume()
    }
  }
}
