import Synchronization
import Testing

@testable import BlurtEngine

/// Records which steps a reset actually ran, and answers each one however the
/// test asks. `InstallReset` is a sweep whose every real effect is irreversible
/// and machine-wide (defaults, the Keychain item, TCC rows, the log files), so
/// the composition is what's covered here — against doubles, never the real
/// ones.
final class ResetSpy: Sendable {
  private struct Flags {
    var clearedSettings = false
    var clearedAPIKey = false
    var resetPermissions = false
    var clearedLogs = false
  }

  private let flags = Mutex(Flags())
  let apiKeyResult: Bool
  let permissionsResult: Bool
  let logsResult: Bool

  var clearedSettings: Bool { flags.withLock(\.clearedSettings) }
  var clearedAPIKey: Bool { flags.withLock(\.clearedAPIKey) }
  var resetPermissions: Bool { flags.withLock(\.resetPermissions) }
  var clearedLogs: Bool { flags.withLock(\.clearedLogs) }

  init(apiKey: Bool = true, permissions: Bool = true, logs: Bool = true) {
    self.apiKeyResult = apiKey
    self.permissionsResult = permissions
    self.logsResult = logs
  }

  func makeReset() -> InstallReset {
    InstallReset(
      clearSettings: { self.flags.withLock { $0.clearedSettings = true } },
      clearAPIKey: {
        self.flags.withLock { $0.clearedAPIKey = true }
        return self.apiKeyResult
      },
      resetPermissions: {
        self.flags.withLock { $0.resetPermissions = true }
        return self.permissionsResult
      },
      clearLogs: {
        self.flags.withLock { $0.clearedLogs = true }
        return self.logsResult
      }
    )
  }
}
