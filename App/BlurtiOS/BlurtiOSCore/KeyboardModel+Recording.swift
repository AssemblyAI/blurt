import BlurtEngine
package import Foundation
import UIKit

extension KeyboardModel {
  /// A part can also have failed, so this doesn't promise the words are there.
  private static let missingWords = "Earlier words missing. Check Library."

  package var recordingSince: Date? { recording?.since }
  // Observe amplitude only where the meter is actually drawn.
  package var recordingLevel: Float { recording?.level ?? 0 }
  package var recordingPreview: String { recording?.preview ?? "" }

  var canRecordHere: Bool { keyboardReady && hasFullAccess && isOnScreen }

  package var voiceState: VoiceState {
    if let recording {
      return VoiceState(phase: recording.phase, isReady: true, isSlowConnection: recording.isSlowConnection)
    }
    if pendingDelivery != nil {
      return VoiceState(phase: .processing, isReady: true)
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
    keyboardReady = hasFullAccess && makeRecorder != nil && store.defaults.data(forKey: KeyboardPreferences.key) != nil
  }

  /// Only an explicit press in a nonsecure field may start a dictation. One
  /// already started may carry on after a lock (`resumeDictation`).
  package func tapMic() {
    resetEditing()
    stylePickerOpen = false
    setLocalError(nil)
    if let recording {
      if recording.phase == .recording { recording.finish() }
      return
    }
    guard pendingDelivery == nil else {
      return
    }
    // A new dictation, not the rest of the last one.
    store.remove(forKey: PausedDictation.key)
    startRecording()
  }

  func startRecording(resuming paused: PausedDictation? = nil) {
    let settingsData = store.defaults.data(forKey: KeyboardPreferences.key)
    keyboardReady = hasFullAccess && makeRecorder != nil && settingsData != nil
    guard canRecordHere, let proxy, !proxy.isPasswordField, let settingsData else {
      return
    }
    guard let settings = try? JSONDecoder().decode(KeyboardPreferences.self, from: settingsData),
      let transcriber = makeTranscriber?()
    else {
      setLocalError("Open Blurt to reconnect.")
      return
    }
    guard let recorder = makeRecorder?() else {
      setLocalError(KeyboardRecording.unavailableMessage)
      return
    }
    guard let document = proxy.safeDocumentIdentifier else {
      return
    }
    let style = settings.style(id: styleMenu?.activeID ?? StyleProfileStore.defaultStyleID)
    let take = KeyboardTake(
      style: style.name,
      isDraft: proxy.isVoiceNote,
      earlierParts: paused?.parts ?? [],
      earlierDuration: paused?.duration ?? 0
    )
    let priorText = take.isDraft ? nil : textBefore(take, in: proxy)
    let recentTranscripts = recent.spokenOldestFirst
    let recording = KeyboardRecording(
      recorder: recorder, document: document, earlierDuration: take.earlierDuration
    ) { [weak self] outcome in
      self?.completeRecording(outcome, document: document, take: take)
    }
    self.take = take
    self.recording = recording
    suggestions.prepareVocabulary(in: store)
    recording.begin(transcriber: transcriber, style: style) { [store, suggestions] in
      TranscriptionContext(
        appName: nil,
        priorText: priorText,
        recentTranscripts: recentTranscripts,
        keyTerms: suggestions.dictationKeyTerms(in: store),
        textShortcuts: settings.shortcuts,
        styleInstructions: style.instructions,
        outputScript: style.script
      )
    }
  }

  /// Drops the whole dictation, including what was said before a lock.
  package func cancel() {
    pendingDelivery?.task?.cancel()
    pendingDelivery = nil
    for part in take?.earlierParts ?? [] {
      leftRecordings.cancel(id: part)
      discardKeyboardResult?(part)
    }
    recording?.cancel()
    recording = nil
    take = nil
  }

  private func playHaptic(_ type: UINotificationFeedbackGenerator.FeedbackType) {
    if store.hapticFeedback { UINotificationFeedbackGenerator().notificationOccurred(type) }
  }

  private func completeRecording(_ outcome: KeyboardRecording.Outcome, document: UUID, take: KeyboardTake) {
    recording = nil
    guard isOnScreen, hasFullAccess else {
      self.take = nil
      return
    }
    if !take.earlierParts.isEmpty, leftRecordings.hasPending(take.earlierParts) {
      self.take = take
      var pending = PendingDelivery(outcome: outcome, document: document, take: take)
      pending.task = Task { @MainActor [weak self] in
        guard let self else {
          return
        }
        await leftRecordings.awaitPending(take.earlierParts)
        guard !Task.isCancelled, pendingDelivery?.take.id == take.id else {
          return
        }
        pendingDelivery = nil
        finishCompletingRecording(outcome, document: document, take: take)
      }
      pendingDelivery = pending
      return
    }
    finishCompletingRecording(outcome, document: document, take: take)
  }

  private func finishCompletingRecording(_ outcome: KeyboardRecording.Outcome, document: UUID, take: KeyboardTake) {
    self.take = nil
    guard isOnScreen, hasFullAccess else {
      return
    }
    let earlier = earlierResults(of: take)
    let isMissingWords = earlier.count < take.earlierParts.count
    switch outcome {
    case .rejected:
      keyboardReady = false
      insertEarlier(earlier, document: document)
      setLocalError("Open Blurt to reconnect.")

    case .failed(let message):
      insertEarlier(earlier, document: document)
      setLocalError(message)
      playHaptic(.error)

    case .silent(let message):
      if insertEarlier(earlier, document: document) {
        if isMissingWords { setLocalError(Self.missingWords) }
        playHaptic(.success)
      } else {
        setLocalError(message)
        playHaptic(.error)
      }

    case let .text(prepared, seconds):
      if take.isDraft {
        guard let proxy = field(document), proxy.isVoiceNote else {
          return
        }
        insertDictation(prepared.text, into: proxy)
        playHaptic(.success)
      } else {
        deliver(prepared, seconds: seconds, take: take, after: earlier, document: document)
      }
    }
  }

  private func deliver(
    _ prepared: PreparedDictation, seconds: Double, take: KeyboardTake, after earlier: [KeyboardResult], document: UUID
  ) {
    let date = Date()
    let result = take.result(prepared, seconds: seconds, after: earlier, date: date)
    guard let proxy = field(document) else {
      let queued = saveJoined(result, replacing: earlier)
      setLocalError(queued ? "Dictation saved to Library" : "Text field changed. Try again.")
      return
    }
    recent.record(prepared.text, at: date, spoken: prepared.spoken, style: take.style)
    insertDictation(result.entry.text, into: proxy)
    playHaptic(.success)
    let queued = saveJoined(result, replacing: earlier)
    if !queued {
      setLocalError("Inserted but not saved to Library")
    } else if earlier.count < take.earlierParts.count {
      setLocalError(Self.missingWords)
    }
  }

  /// One Library entry for the whole dictation. The parts go only once it is saved.
  private func saveJoined(_ result: KeyboardResult, replacing parts: [KeyboardResult]) -> Bool {
    guard saveKeyboardResult?(result) == true else {
      return false
    }
    for part in parts { discardKeyboardResult?(part.entry.id) }
    return true
  }

  /// The words from before the lock are ready even when the rest failed.
  @discardableResult
  private func insertEarlier(_ earlier: [KeyboardResult], document: UUID) -> Bool {
    guard !earlier.isEmpty, let proxy = field(document) else {
      return false
    }
    insertDictation(KeyboardTake.joined(earlier.map(\.entry.text)), into: proxy)
    return true
  }

  /// The field the dictation started in, if it still has the cursor.
  private func field(_ document: UUID) -> (any UITextDocumentProxy)? {
    guard let proxy, proxy.safeDocumentIdentifier == document, !proxy.isPasswordField else {
      return nil
    }
    return proxy
  }
}
