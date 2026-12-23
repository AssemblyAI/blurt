import BlurtEngine
package import Foundation
import UIKit

extension KeyboardModel {
  package var recordingSince: Date? { recording?.since }
  // Observe amplitude only where the meter is actually drawn.
  package var recordingLevel: Float { recording?.level ?? 0 }
  package var recordingPreview: String { recording?.preview ?? "" }

  var canRecordHere: Bool { keyboardReady && hasFullAccess && isOnScreen }

  package var voiceState: VoiceState {
    if let recording {
      return VoiceState(phase: recording.phase, isReady: true)
    }
    return VoiceState(phase: .idle, isReady: canRecordHere)
  }

  package var statusLine: String? {
    guard hasFullAccess else {
      return "Allow Full Access in Settings"
    }
    return localError ?? (canRecordHere ? nil : "Open Blurt to finish setup.")
  }

  package func updatePreviewField(_ document: UUID?) {
    guard let recording, document != recording.document || proxy?.isPasswordField != false else {
      return
    }
    recording.hidePreview()
  }

  func refreshKeyboardAccess() {
    let hasPreferences = unsafe store.defaults.data(forKey: KeyboardPreferences.key) != nil
    keyboardReady = hasFullAccess && makeRecorder != nil && hasPreferences
  }

  /// Only an explicit press in a nonsecure field may start capture.
  package func tapMic() {
    resetEditing()
    stylePickerOpen = false
    setLocalError(nil)
    if let recording {
      if recording.phase == .recording { recording.finish() }
      return
    }
    refreshKeyboardAccess()
    guard canRecordHere, let proxy, !proxy.isPasswordField else {
      return
    }
    guard let settings = store.read(KeyboardPreferences.self, forKey: KeyboardPreferences.key),
      let transcriber = makeTranscriber?()
    else {
      setLocalError("Open Blurt to reconnect.")
      return
    }
    guard let recorder = makeRecorder?() else {
      setLocalError(KeyboardRecording.unavailableMessage)
      return
    }
    let document = proxy.documentIdentifier
    let isDraft = proxy.isVoiceNote
    let style = settings.style(id: styleMenu?.activeID ?? StyleProfileStore.defaultStyleID)
    let context = TranscriptionContext(
      appName: nil,
      priorText: isDraft ? nil : proxy.documentContextBeforeInput,
      recentTranscripts: recent.spokenOldestFirst,
      keyTerms: suggestions.dictationKeyTerms(in: store),
      textShortcuts: settings.shortcuts,
      styleInstructions: style.instructions,
      outputScript: style.script
    )
    let recording = KeyboardRecording(recorder: recorder, document: document) { [weak self] outcome in
      self?.completeRecording(
        outcome, document: document, isDraft: isDraft, style: style.name
      )
    }
    self.recording = recording
    recording.begin(transcriber: transcriber, context: context, style: style)
  }

  package func cancel() {
    recording?.cancel()
    recording = nil
  }

  private func playHaptic(_ type: UINotificationFeedbackGenerator.FeedbackType) {
    if store.hapticFeedback { UINotificationFeedbackGenerator().notificationOccurred(type) }
  }

  private func completeRecording(
    _ outcome: KeyboardRecording.Outcome, document: UUID, isDraft: Bool, style: String?
  ) {
    recording = nil
    guard isOnScreen, hasFullAccess else {
      return
    }
    switch outcome {
    case .rejected:
      keyboardReady = false
      setLocalError("Open Blurt to reconnect.")

    case .failed(let message):
      setLocalError(message)
      playHaptic(.error)

    case let .text(prepared, seconds):
      let text = prepared.text
      if isDraft {
        guard let proxy, proxy.documentIdentifier == document, proxy.isVoiceNote, !proxy.isPasswordField else {
          return
        }
        insertDictation(text, into: proxy)
        playHaptic(.success)
        return
      }
      let date = Date()
      let saved = SavedTranscript(kind: .dictation, date: date, text: text, style: style)
      let queued = saveKeyboardResult?(KeyboardResult(entry: saved, duration: seconds)) ?? false
      guard let proxy, proxy.documentIdentifier == document, !proxy.isPasswordField else {
        setLocalError(queued ? "Dictation saved to Library" : "Text field changed. Try again.")
        return
      }
      recent.record(text, at: date, spoken: prepared.spoken, style: style)
      insertDictation(text, into: proxy)
      playHaptic(.success)
      if !queued { setLocalError("Inserted but not saved to Library") }
    }
  }
}
