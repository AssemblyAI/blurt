import Dispatch
import Foundation

/// Asks iOS to keep this extension running until `release`, or until its
/// allowance runs out. Best-effort: refused, the process may be suspended.
nonisolated struct ProcessHold: Sendable {
  private let finished = DispatchSemaphore(value: 0)

  init(reason: String) {
    // The activity lasts as long as its block does, so the block waits, on the
    // system's own queue. iOS calls it again, expired, when time is up.
    ProcessInfo.processInfo.performExpiringActivity(withReason: reason) { @Sendable [finished] expired in
      if expired {
        finished.signal()
      } else {
        finished.wait()
      }
    }
  }

  func release() { finished.signal() }
}
