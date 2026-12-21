/// The keyboard mic is actionable at rest and while recording. Startup and
/// transcription show progress, with Cancel available throughout.
package nonisolated struct VoiceState: Equatable {
  package enum Phase {
    case idle, connecting, recording, processing
  }

  package let phase: Phase
  package let isReady: Bool
  package let level: Float

  package var isRecording: Bool { phase == .recording }
  package var isWorking: Bool { phase != .idle }
  package var dimmed: Bool { !isReady || (isWorking && !isRecording) }

  package var accessibilityLabel: String {
    isRecording ? "Finish dictation" : "Start dictation"
  }

  package var activity: String? {
    switch phase {
    case .connecting:
      "Starting…"

    case .recording:
      "Listening…"

    case .processing:
      "Transcribing…"

    case .idle:
      nil
    }
  }

  init(phase: Phase, isReady: Bool, level: Float = 0) {
    self.phase = phase
    self.isReady = isReady
    self.level = level
  }
}
