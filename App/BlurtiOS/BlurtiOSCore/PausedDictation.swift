import Foundation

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

  func canResume(at now: Date) -> Bool {
    (0...Self.window).contains(now.timeIntervalSince(date))
  }
}
