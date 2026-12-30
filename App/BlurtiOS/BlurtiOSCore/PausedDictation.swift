import Foundation
import UIKit

/// A dictation the screen lock or an app switch cut off. The words said so far
/// are in the Library queue under `parts`. This records only where to carry on.
nonisolated struct PausedDictation: Codable, Equatable {
  static let key = "pausedDictation"
  /// Long enough to unlock the phone, short enough that the microphone never
  /// turns on in a field the user has forgotten.
  static let window: TimeInterval = 120

  /// Queue entries in the order they were spoken. One may still be transcribing.
  let parts: [UUID]
  let document: UUID
  let date: Date
  let duration: Double
  let fingerprint: FieldFingerprint?

  init(
    parts: [UUID],
    document: UUID,
    date: Date,
    duration: Double,
    fingerprint: FieldFingerprint? = nil
  ) {
    self.parts = parts
    self.document = document
    self.date = date
    self.duration = duration
    self.fingerprint = fingerprint
  }

  func canResume(at now: Date) -> Bool {
    (0...Self.window).contains(now.timeIntervalSince(date))
  }

  @MainActor
  func matches(_ proxy: any UITextDocumentProxy) -> Bool {
    guard !proxy.isPasswordField, !proxy.isVoiceNote, let current = proxy.safeDocumentIdentifier else {
      return false
    }
    if current == document {
      return true
    }
    guard let fingerprint else {
      return false
    }
    return FieldFingerprint(proxy: proxy) == fingerprint
  }
}
