#if os(macOS)
  import Foundation
  import os

  /// Deletes audio Blurt made — a recording or a read-aloud clip — logging a
  /// failure rather than reporting it: the entry is gone either way.
  enum OwnedAudioCleanup {
    static func remove(_ url: URL, reason: String) {
      do {
        try FileManager.default.removeItem(at: url)
      } catch {
        HostIdentity.current.logger("Transcripts").error("Could not remove \(reason, privacy: .public).")
      }
    }
  }
#endif
