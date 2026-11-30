import AssemblyAI

extension TranscriptsModel {
  /// A file or recording on its way to a transcript — its Library row's
  /// progress, and its page's when that's open (`+Transcribing.swift`).
  enum Job: Equatable {
    case running(AsyncTranscriptionClient.Phase)
    /// Ended without a transcript while its page was closed: what the page
    /// says when the entry is next opened. `canRetry`: a failure, not "no
    /// speech", which the same audio would only find again.
    case failed(message: String, canRetry: Bool)

    var isRunning: Bool {
      if case .running = self { true } else { false }
    }
  }
}
