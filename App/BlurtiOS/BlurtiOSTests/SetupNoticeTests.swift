import BlurtEngine
import Testing

@testable import BlurtiOS
@testable import BlurtiOSCore

/// What the keyboard says for each setup blocker (`DictationCoordinator.setupNotice`).
/// The switch is exhaustive, so a new blocker can't compile without a line;
/// this pins that no two blockers read alike unless they share a fix.
@Suite("Setup notices")
struct SetupNoticeTests {
  /// Every setup blocker, with the fix the keyboard's line has to point at.
  private static let blockers: [(BlurtError, fix: String)] = [
    (.microphonePermissionMissing, "allow the microphone"),
    (.apiKeyMissing, "enter a key in the app"),
    (.apiKeyRejected, "enter a key in the app"),
    (.accessibilityPermissionMissing, "none in the app"),
  ]

  /// The line the keyboard shows: the reason's when there is one, else the message.
  private static func line(for blocker: BlurtError) -> String {
    let notice = DictationCoordinator.setupNotice(for: blocker)
    return notice.reason?.line ?? notice.message
  }

  @Test("every listed blocker is a setup blocker, with a message of its own")
  func everyBlockerHasItsOwnMessage() {
    for (blocker, _) in Self.blockers {
      #expect(PipelinePhase.failed(blocker).setupBlocker == blocker)
    }
    let messages = Self.blockers.map { DictationCoordinator.setupNotice(for: $0.0).message }
    #expect(Set(messages).count == messages.count)
  }

  @Test("two blockers share the keyboard's line only when they share a fix")
  func sharedLinesShareAFix() {
    for (first, firstFix) in Self.blockers {
      for (second, secondFix) in Self.blockers where Self.line(for: first) == Self.line(for: second) {
        #expect(firstFix == secondFix, "\(first) and \(second) both say \(Self.line(for: first))")
      }
    }
  }

  @Test("a missing Accessibility grant doesn't ask for an API key")
  func accessibilityIsNotAKeyProblem() {
    let notice = DictationCoordinator.setupNotice(for: .accessibilityPermissionMissing)
    #expect(notice.reason == nil)
    #expect(Self.line(for: .accessibilityPermissionMissing) != VoiceNotice.Copy.noKey)
  }
}
