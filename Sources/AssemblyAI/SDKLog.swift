#if canImport(os)
  import os
#endif

/// The SDK's own log, apart from any app's: transport faults, and the dictation
/// client's latency lines unless the caller hands it a logger of its own.
enum SDKLog {
  static let transport = Logger(subsystem: "com.assemblyai.sdk", category: "Transport")
  /// The dictation round trip's latency lines: connect vs inference, the
  /// server's own timings and `session_id`.
  static let dictation = Logger(subsystem: "com.assemblyai.sdk", category: "Dictation")
  /// Refused or failed OAuth calls: the route, the status and the server's own
  /// error fields. Never a token.
  static let oauth = Logger(subsystem: "com.assemblyai.sdk", category: "OAuth")
}
