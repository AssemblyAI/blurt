import Dispatch
import Foundation
import Synchronization

/// One child pipe, read to EOF on a background thread so the child never blocks
/// on a full buffer while the caller waits for it to exit.
nonisolated final class PipeDrain: Sendable {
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

  /// Everything the child wrote, trimmed. Returns once the pipe hit EOF.
  func finish() -> String {
    done.wait()
    return text.withLock { $0 }
  }
}
