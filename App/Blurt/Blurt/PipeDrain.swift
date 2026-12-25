import Dispatch
import Foundation
import Synchronization

/// One child pipe, read to EOF on a background thread so the child never blocks
/// on a full buffer while the caller waits for it to exit.
nonisolated final class PipeDrain: Sendable {
  private static let closeGraceTimeout = DispatchTimeInterval.milliseconds(100)

  let pipe = Pipe()
  private let done = DispatchGroup()
  private let text = Mutex("")

  func start() {
    done.enter()
    DispatchQueue.global(qos: .userInitiated).async { [self] in
      defer { done.leave() }
      let data = (try? pipe.fileHandleForReading.readToEnd()) ?? Data()
      let output = String(bytes: data, encoding: .utf8)?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
      text.withLock { $0 = output }
    }
  }

  /// Everything the child wrote, trimmed. Waits at most `timeout` for EOF,
  /// then closes the read end so a grandchild keeping the descriptor open
  /// cannot block the caller indefinitely.
  @discardableResult
  func finish(timeout: DispatchTimeInterval = .seconds(1)) -> String {
    if done.wait(timeout: .now() + timeout) == .timedOut {
      closeReadingEnd()
      _ = done.wait(timeout: .now() + Self.closeGraceTimeout)
    }
    return text.withLock { $0 }
  }

  private func closeReadingEnd() {
    do {
      try pipe.fileHandleForReading.close()
    } catch {
      // Already closed or invalidated by child teardown.
    }
  }
}
