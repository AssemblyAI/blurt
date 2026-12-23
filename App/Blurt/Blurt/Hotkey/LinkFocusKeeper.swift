import AppKit
import BlurtEngine
import Foundation

/// Hands focus back to the app the user was in when a dictation link
/// (`blurt://dictate`) brought Blurt to the front. LaunchServices activates
/// the app a link opens unless its opener asks it not to, and a dictation
/// pastes into the app in front at its press — so without this, a link
/// bound in Raycast or Shortcuts would dictate into Blurt's own window.
///
/// It remembers the last other app to come to the front, and when Blurt
/// became active; whether the link took focus is the engine's call
/// (`DictationLink.tookFocus`), and so are the order presses run in and when a
/// queued one is dropped (`LinkPressQueue`, where they are tested).
final class LinkFocusKeeper {
  /// How long to wait for the app handed focus to come back to the front
  /// before pressing anyway: an activation lands in a frame or two.
  private static let returnBudget = Duration.milliseconds(500)
  private static let returnPoll = Duration.milliseconds(20)

  /// The last app other than Blurt to become active.
  private var previous: NSRunningApplication?
  /// When Blurt last became the active app.
  private var becameActive: ContinuousClock.Instant?
  /// The presses, in link order, and their hand-backs.
  private let presses = LinkPressQueue()
  /// Kept so `deinit` can deregister them; `nonisolated(unsafe)` because the
  /// nonisolated deinit reads them, as in `MediaPauseController` (written once
  /// in init, read once in deinit).
  nonisolated(unsafe) private var workspaceObserver: (any NSObjectProtocol)?
  /// Same confinement as `workspaceObserver`: written once in init, read once in deinit.
  nonisolated(unsafe) private var activeObserver: (any NSObjectProtocol)?

  /// `queue: nil`, not `.main`: both post on the main thread, and delivery
  /// through the main queue lags a run-loop pass — long enough for the link's
  /// open to arrive first and read the activation before this one.
  init() {
    unsafe workspaceObserver = NSWorkspace.shared.notificationCenter.addObserver(
      forName: NSWorkspace.didActivateApplicationNotification, object: nil, queue: nil
    ) { [weak self] note in
      // Read here: a `Notification` can't cross into the main-actor closure.
      let app = note.userInfo?[NSWorkspace.applicationUserInfoKey] as? NSRunningApplication
      MainActor.assumeIsolated {
        guard let app, app != NSRunningApplication.current else {
          return
        }
        self?.previous = app
      }
    }
    unsafe activeObserver = NotificationCenter.default.addObserver(
      forName: NSApplication.didBecomeActiveNotification, object: nil, queue: nil
    ) { [weak self] _ in
      MainActor.assumeIsolated { self?.becameActive = .now }
    }
  }

  /// Runs `press` with the app the user was in back in front, when opening
  /// the link took it away; at once otherwise. Presses run in the order the
  /// links were opened (`LinkPressQueue`), so a quick start-then-stop can't
  /// run as stop-then-start.
  func returningFocus(then press: @escaping @MainActor () -> Void) {
    presses.run(handBack: handBack(), onFailedReturn: { NSSound.beep() }, press: press)
  }

  /// Hands focus back to the app the user was in and waits for it to come to
  /// the front, or nil when the link didn't take focus (or that app is gone).
  private func handBack() -> LinkPressQueue.HandBack? {
    let activeFor = NSApp.isActive ? becameActive.map { ContinuousClock.now - $0 } : nil
    guard DictationLink.tookFocus(activeFor: activeFor), let previous, !previous.isTerminated else {
      return nil
    }
    return {
      previous.activate()
      let back = try? await ContinuousClock().poll(for: Self.returnBudget, every: Self.returnPoll) {
        await MainActor.run { NSWorkspace.shared.frontmostApplication == previous }
      }
      return back == true
    }
  }

  deinit {
    if let registeredWorkspace = unsafe workspaceObserver {
      NSWorkspace.shared.notificationCenter.removeObserver(registeredWorkspace)
    }
    if let registeredActive = unsafe activeObserver {
      NotificationCenter.default.removeObserver(registeredActive)
    }
  }
}
