import Foundation

#if os(macOS)
  // How a failed job reads on the pill and in the public log: a command's, and
  // the router's rewrites, compositions and reads, which share both.
  extension VoiceCommandRun {
    /// An error's name for the public log, never its payload: each error type's
    /// own exhaustive name (`VoiceCommandError.unsafeURL`, not the URL it
    /// holds), else just the type. Every failure log line puts this in public
    /// and the error's description in private.
    static func logName(of error: any Error) -> String {
      if let commandError = error as? VoiceCommandError {
        return "VoiceCommandError.\(commandError.logName)"
      }
      if let blurtError = error as? BlurtError {
        return "BlurtError.\(blurtError.diagnosticName)"
      }
      // A network failure's code says which one — a timeout (-1001), no
      // connection (-1009) — and carries nothing of the request.
      if let urlError = error as? URLError {
        return "URLError(\(urlError.code.rawValue))"
      }
      return String(describing: type(of: error))
    }

    /// What the pill shows for a failed rewrite or command. A `BlurtError` (a
    /// missing key) reads as a dictation's would; a command's own errors name
    /// the app on the pill where that's the diagnosis; the rest (the rewriter's,
    /// the gateway's) say what went wrong behind the hover.
    static func failure(_ error: any Error) -> OverlayUIState {
      if let blurtError = error as? BlurtError {
        return PipelinePhase.failed(blurtError).overlayState
      }
      if let commandError = error as? VoiceCommandError {
        return .error(message: commandError.userMessage, notice: commandError.pillNotice)
      }
      if let failure = NetworkFailure.classify(error) {
        return .error(message: error.localizedDescription, notice: failure.pillNotice)
      }
      return .error(message: error.localizedDescription)
    }
  }
#endif
