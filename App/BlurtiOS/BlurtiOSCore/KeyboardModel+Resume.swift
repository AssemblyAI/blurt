import BlurtEngine
import Foundation
import UIKit
import os

extension KeyboardModel {
  /// The keyboard is going away: capture ends, and what was said is transcribed
  /// and saved to the Library. A dictation cut off before the user finished it
  /// can carry on when they come back (`resumeDictation`).
  package func leave() {
    let log = HostIdentity.current.logger("KeyboardResume")
    if let pending = pendingDelivery {
      leavePendingDelivery(pending, log: log)
      return
    }
    guard let recording, let take else {
      return
    }
    let wasFinished = recording.phase == .processing && !recording.lostMicrophone
    let saved =
      !take.isDraft && recording.leave(completing: completionAfterLeaving(take))
    if saved { leftRecordings.register(recording, for: take.id) } else { recording.cancel() }
    if !wasFinished, !take.isDraft, saved || take.isResumed, let document = recording.document {
      let parts = take.earlierParts + (saved ? [take.id] : [])
      let duration = take.earlierDuration + (saved ? recording.duration : 0)
      pauseDictation(parts: parts, document: document, duration: duration)
      log.notice(
        "Paused: doc=\(document.uuidString, privacy: .public) saved=\(saved, privacy: .public) parts=\(parts.count, privacy: .public)"
      )
    } else {
      log.notice(
        "Not paused: wasFinished=\(wasFinished, privacy: .public) isDraft=\(take.isDraft, privacy: .public) saved=\(saved, privacy: .public)"
      )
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
    guard let proxy else {
      log.notice("Not resumed: no text field.")
      return
    }
    guard paused.matches(proxy) else {
      let current = proxy.safeDocumentIdentifier?.uuidString ?? "nil"
      log.notice(
        "Not resumed: a different text field (paused=\(paused.document.uuidString, privacy: .public) current=\(current, privacy: .public))."
      )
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

  private func pauseDictation(parts: [UUID], document: UUID, duration: Double) {
    let paused = PausedDictation(
      parts: parts,
      document: document,
      date: Date(),
      duration: duration,
      fingerprint: proxy.map(FieldFingerprint.init)
    )
    store.write(paused, forKey: PausedDictation.key)
  }

  private func leavePendingDelivery(_ pending: PendingDelivery, log: Logger) {
    pending.task?.cancel()
    pendingDelivery = nil
    take = nil
    guard !pending.take.isDraft else {
      return
    }
    let saved: Bool
    let addedDuration: Double
    if case let .text(prepared, seconds) = pending.outcome {
      saved = saveKeyboardResult?(pending.take.result(prepared, seconds: seconds)) ?? false
      addedDuration = saved ? seconds : 0
    } else {
      saved = false
      addedDuration = 0
    }
    guard saved || pending.take.isResumed else {
      return
    }
    let parts = pending.take.earlierParts + (saved ? [pending.take.id] : [])
    pauseDictation(parts: parts, document: pending.document, duration: pending.take.earlierDuration + addedDuration)
    log.notice("Paused pending delivery: doc=\(pending.document.uuidString, privacy: .public)")
  }

  /// Never inserts: by now the cursor may be anywhere. Holds no model, which
  /// may be gone too, and says what happened only if the keyboard is back.
  private func completionAfterLeaving(_ take: KeyboardTake) -> (KeyboardRecording.Outcome) -> Void {
    let registry = leftRecordings
    return { [weak self, saveKeyboardResult] outcome in
      guard !registry.isCancelled(take.id) else {
        registry.finish(id: take.id)
        return
      }
      let log = HostIdentity.current.logger("KeyboardResume")
      let message: String
      switch outcome {
      case let .text(prepared, seconds):
        let queued = saveKeyboardResult?(take.result(prepared, seconds: seconds)) ?? false
        log.notice(
          "Left recording finished: chars=\(prepared.text.count, privacy: .public) queued=\(queued, privacy: .public)"
        )
        message = queued ? "Dictation saved to Library" : "Dictation not saved. Try again."

      case .failed(let reason):
        log.notice("Left recording failed: \(reason, privacy: .public)")
        message = reason

      case .silent(let reason):
        log.notice("Left recording silent: \(reason, privacy: .public)")
        message = reason

      case .rejected:
        log.notice("Left recording rejected.")
        message = "Open Blurt to reconnect."
      }
      // Wake any resumed controller awaiting this part only after the file is on disk.
      registry.finish(id: take.id)
      if let self, isOnScreen, isSettled { setLocalError(message) }
    }
  }
}
