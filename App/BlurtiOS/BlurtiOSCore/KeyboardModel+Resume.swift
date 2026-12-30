import BlurtEngine
import Foundation
import UIKit
import os

extension KeyboardModel {
  /// The keyboard is going away: capture ends, and what was said is transcribed
  /// and saved to the Library. A dictation cut off before the user finished it
  /// can carry on when they come back (`resumeDictation`).
  package func leave() {
    guard let recording, let take else {
      return
    }
    let wasFinished = recording.phase == .processing && !recording.lostMicrophone
    let saved =
      !take.isDraft && recording.leave(completing: completionAfterLeaving(take))
    if saved { leftRecordings[take.id] = recording } else { recording.cancel() }
    if !wasFinished, !take.isDraft, saved || take.isResumed, let document = recording.document {
      let paused = PausedDictation(
        parts: take.earlierParts + (saved ? [take.id] : []),
        document: document,
        date: Date(),
        duration: take.earlierDuration + (saved ? recording.duration : 0)
      )
      store.write(paused, forKey: PausedDictation.key)
    }
    self.recording = nil
    self.take = nil
  }

  /// Turns the microphone back on for a dictation the user started and never
  /// finished, only in its own field and only within `PausedDictation.window`.
  /// Call it once the host is active: WebKit can't open the microphone before.
  package func resumeDictation() {
    guard isOnScreen, isSettled, let paused = store.read(PausedDictation.self, forKey: PausedDictation.key) else {
      return
    }
    let log = HostIdentity.current.logger("KeyboardResume")
    guard paused.canResume(at: Date()) else {
      store.remove(forKey: PausedDictation.key)
      log.notice("Not resumed: too long since the dictation was cut off.")
      return
    }
    guard proxy?.safeDocumentIdentifier == paused.document else {
      log.notice("Not resumed: a different text field.")
      return
    }
    store.remove(forKey: PausedDictation.key)
    resetEditing()
    setLocalError(nil)
    startRecording(resuming: paused)
    log.notice("Resumed: \(self.isSettled ? "no" : "yes", privacy: .public)")
  }

  /// The parts from before each lock that are ready. One is absent while it is
  /// still transcribing, if it failed, or once the app has imported it.
  func earlierResults(of take: KeyboardTake) -> [KeyboardResult] {
    take.earlierParts.compactMap { queuedKeyboardResult?($0) }
  }

  /// What the transcriber should treat as already written: the field's text,
  /// then the words from before the lock that aren't in it yet.
  func textBefore(_ take: KeyboardTake, in proxy: any UITextDocumentProxy) -> String? {
    let before = proxy.documentContextBeforeInput
    let earlier = KeyboardTake.joined(earlierResults(of: take).map(\.entry.text))
    guard !earlier.isEmpty else {
      return before
    }
    return (before ?? "") + InsertionSeparator.withLeadingSeparator(earlier, after: before)
  }

  /// Never inserts: by now the cursor may be anywhere. Holds no model, which
  /// may be gone too, and says what happened only if the keyboard is back.
  private func completionAfterLeaving(_ take: KeyboardTake) -> (KeyboardRecording.Outcome) -> Void {
    { [weak self, saveKeyboardResult] outcome in
      self?.leftRecordings[take.id] = nil
      let message: String
      switch outcome {
      case let .text(prepared, seconds):
        let queued = saveKeyboardResult?(take.result(prepared, seconds: seconds)) ?? false
        message = queued ? "Dictation saved to Library" : "Dictation not saved. Try again."

      case .failed(let reason), .silent(let reason):
        message = reason

      case .rejected:
        message = "Open Blurt to reconnect."
      }
      if let self, isOnScreen, isSettled { setLocalError(message) }
    }
  }
}
