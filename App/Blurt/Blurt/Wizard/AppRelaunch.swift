import AppKit
import BlurtEngine
import OSLog

/// Replaces the running Blurt process with a fresh instance of the same bundle.
///
/// Used both after a full `ResetSection` sweep (so macOS re-presents per-process
/// TCC prompts) and from `PermissionsStepView` when an Accessibility grant looks
/// stuck (so launch-time signing-identity migration and fresh TCC reads run).
enum AppRelaunch {
  /// Spawns a detached shell that waits briefly for this process to exit and
  /// opens the same app bundle with `-n`, then terminates the current process.
  ///
  /// The bundle path is passed as a positional argument (`$0`) rather than
  /// interpolated into the script, so a path with spaces (`/Applications/Blurt
  /// Dev.app`) can't split into two words.
  static func relaunch(reason: String) {
    let relauncher = Process()
    relauncher.executableURL = URL(fileURLWithPath: "/bin/sh")
    relauncher.arguments = ["-c", "sleep 1; /usr/bin/open -n \"$0\"", Bundle.main.bundlePath]
    do {
      try relauncher.run()
    } catch {
      HostIdentity.current.logger(reason).error(
        "relaunch failed to spawn: \(error.localizedDescription, privacy: .public)"
      )
    }
    NSApp.terminate(nil)
  }
}
