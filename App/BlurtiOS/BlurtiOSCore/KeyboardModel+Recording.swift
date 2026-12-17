import BlurtEngine
import Foundation
import UIKit

extension KeyboardModel {
  package var recordingSince: Date? { localRecording?.since ?? snapshot.recordingSince }

  var canRecordHere: Bool {
    keyboardReady && hasFullAccess && isOnScreen && (!isListening || missingHeartbeat) && snapshot.state.isSettled
      && (handshake.isIdle || handshake.unreadyReason != nil)
  }

  /// A force-quit can leave a ready lease behind for 15 seconds. Appearance
  /// requests a fresh heartbeat. After one retry interval, an older record
  /// alone cannot route a new press to the terminated process.
  private var missingHeartbeat: Bool {
    guard let appearedAt, let listeningState, listeningState.writtenAt < appearedAt else {
      return false
    }
    return now().timeIntervalSince(appearedAt) >= handshake.retryDelay
  }

  func refreshKeyboardAccess() {
    keyboardReady = hasFullAccess && makeRecorder != nil && store.defaults.data(forKey: KeyboardPreferences.key) != nil
  }

  /// A live app window keeps its existing route. With no window, only an
  /// explicit press in a nonsecure field can start keyboard capture.
  func handleLocalPress() -> Bool {
    if let localRecording {
      localTouch = elapsed
      localRecording.finish()
      return true
    }
    refreshKeyboardAccess()
    guard canRecordHere else {
      return false
    }
    // This press belongs to the keyboard. Never forward its down or up
    // to the app if the field or a dependency disappears during startup.
    localTouch = elapsed
    guard let proxy, !proxy.isPasswordField else {
      return true
    }
    guard let settings = store.read(KeyboardPreferences.self, forKey: KeyboardPreferences.key),
      let transcriber = makeTranscriber?()
    else {
      localError = "Open Blurt to reconnect."
      return true
    }
    guard let recorder = makeRecorder?() else {
      localError = KeyboardRecording.unavailableMessage
      return true
    }
    let document = proxy.documentIdentifier
    let isDraft = proxy.isVoiceNote
    let style = settings.style(id: styleMenu?.activeID ?? StyleProfileStore.defaultStyleID)
    let context = TranscriptionContext(
      appName: nil,
      priorText: isDraft ? nil : proxy.documentContextBeforeInput,
      recentTranscripts: localRecent.spokenOldestFirst,
      keyTerms: store.dictationKeyTerms(including: store.lexiconNames),
      textShortcuts: settings.shortcuts,
      styleInstructions: style.instructions,
      outputScript: style.script
    )
    let recording = KeyboardRecording(recorder: recorder) { [weak self] outcome in
      self?.completeRecording(
        outcome, document: document, isDraft: isDraft, shortcuts: settings.shortcuts, style: style.name
      )
    }
    localRecording = recording
    recording.begin(transcriber: transcriber, context: context, style: style)
    return true
  }

  func cancelLocalRecording() {
    localRecording?.cancel()
    localRecording = nil
    localTouch = nil
  }

  private func completeRecording(
    _ outcome: KeyboardRecording.Outcome, document: UUID, isDraft: Bool, shortcuts: [TextShortcut], style: String?
  ) {
    let phase = localRecording?.phase ?? .idle
    localRecording = nil
    guard isOnScreen, hasFullAccess else {
      return
    }
    switch outcome {
    case .rejected:
      keyboardReady = false
      hop(reason: .noKey)

    case .failed(let message):
      localError = message
      haptics(from: phase, to: .error)

    case let .text(spoken, seconds):
      let text = TextShortcutExpander.expand(spoken, using: shortcuts)
      if isDraft {
        guard let proxy, proxy.documentIdentifier == document, proxy.isVoiceNote, !proxy.isPasswordField else {
          return
        }
        insertDictation(text, into: proxy)
        haptics(from: .processing, to: .pasted)
        return
      }
      let date = now()
      let saved = SavedTranscript(kind: .dictation, date: date, text: text, style: style)
      let queued = saveKeyboardResult?(KeyboardResult(entry: saved, duration: seconds)) ?? false
      guard let proxy, proxy.documentIdentifier == document, !proxy.isPasswordField else {
        localError = queued ? "Saved to Library" : "Text field changed. Try again."
        return
      }
      localRecent.record(text, at: date, spoken: spoken, style: style)
      insertDictation(text, into: proxy)
      haptics(from: .processing, to: .pasted)
      if !queued { localError = "Couldn’t save to Library" }
    }
  }
}
