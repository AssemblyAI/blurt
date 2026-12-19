/// The order and hand-back rules for presses that arrive by dictation link
/// (`blurt://dictate`), apart from the app activation they wait on, so a test
/// can script "focus came back" and "focus never came back" (#602). The Mac
/// app's `LinkFocusKeeper` reads which app to hand focus to and whether the
/// link took focus (`DictationLink.tookFocus`), and supplies the hand-back.
///
/// Presses run in the order their links were opened, so a quick start-then-stop
/// can't run as stop-then-start. A press that needs focus handed back waits for
/// it, and every press queued behind that one runs only if the hand-back
/// succeeded: had focus never left Blurt, it would dictate into Blurt's own
/// window (#556).
@preconcurrency
@MainActor
public final class LinkPressQueue {
  /// Hands focus back to the app the user was in and waits for it to come to
  /// the front: true once it has, false if it didn't in time.
  public typealias HandBack = @MainActor () async -> Bool

  /// A press waiting for its hand-back; later links queue behind it. Readable
  /// so a test can wait the queue out.
  private(set) var pending: Task<Void, Never>?
  /// How many presses `pending` stands for.
  private var waiting = 0
  /// Whether the in-flight hand-back brought the user's app back to the front.
  private var focusReturnSucceeded = false  // mutate-ok: every hand-back resets it before any queued press reads it

  /// An empty queue: the first link's press runs at once or hands focus back.
  public init() {
    // Nothing waiting.
  }

  /// Runs `press` in link order. `handBack` is nil when the link didn't take
  /// focus (or there is no app to give it back to): the press runs at once,
  /// unless presses are already waiting. A failed hand-back drops its press
  /// and those behind it, and calls `onFailedReturn` (the app beeps).
  @preconcurrency
  public func run(
    handBack: HandBack?,
    onFailedReturn: @escaping @MainActor () -> Void,
    press: @escaping @MainActor () -> Void
  ) {
    if pending != nil {
      enqueue { [weak self] in
        // A queued press rides behind the in-flight hand-back: if focus never
        // left Blurt, firing now would dictate into Blurt's own window.
        guard let self, focusReturnSucceeded else {
          return
        }
        press()
      }
      return
    }
    guard let handBack else {
      press()
      return
    }
    focusReturnSucceeded = false
    enqueue { [weak self] in
      // Still not back: a press now would dictate into Blurt's own window.
      guard await handBack() else {
        onFailedReturn()
        return
      }
      self?.focusReturnSucceeded = true
      press()
    }
  }

  /// Runs `work` after every press already waiting, and clears `pending`
  /// once the last of them is done.
  private func enqueue(_ work: @escaping @MainActor () async -> Void) {
    let ahead = pending
    waiting += 1
    pending = Task { [weak self] in
      await ahead?.value
      await work()
      guard let self else {
        return
      }
      waiting -= 1
      if waiting == 0 { pending = nil }
    }
  }
}
