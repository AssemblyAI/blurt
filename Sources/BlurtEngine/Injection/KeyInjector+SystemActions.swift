#if os(macOS)
  import AppKit
  import ApplicationServices
  import CoreGraphics

  // The system side effects behind `KeyInjector`'s injectable seams: the default
  // implementations of app activation, the frontmost-wait (`Clock.poll`), the
  // Accessibility-trust check, and the synthesized ⌘V (built and posted through
  // `SyntheticInput`). Split out from the actor's paste orchestration
  // (`KeyInjector.swift`) because these are pure AppKit/CoreGraphics glue with no
  // actor state — the only place `KeyInjector` needs CoreGraphics or
  // ApplicationServices at all. `static`, not `private`, so the initializers in
  // `KeyInjector.swift` can wire them as the defaults across the file boundary.
  extension KeyInjector {
    /// How long a paste waits for its target to come frontmost, and how often it
    /// looks. On the press→paste path, so the budget is what bounds the freeze.
    static let frontmostWaitBudget: Duration = .milliseconds(350)
    static let frontmostPollInterval: Duration = .milliseconds(10)

    /// The US-ANSI position of V (`kVK_ANSI_V`): only the fallback for when the
    /// user's layout can't be read. Spelled as a literal because the Carbon
    /// constant isn't importable in the tests that pin it.
    static let ansiV: CGKeyCode = 0x09

    static func activate(_ app: NSRunningApplication) -> Bool {
      app.activate()
    }

    static func waitUntilFrontmost(_ app: NSRunningApplication) async throws -> Bool {
      let pid = app.processIdentifier
      return try await ContinuousClock().poll(for: frontmostWaitBudget, every: frontmostPollInterval) {
        await isFrontmost(pid)
      }
    }

    /// Whether `pid` owns the frontmost application right now. Named rather than
    /// inlined so the poll and the post-deadline check share one expression — and so
    /// neither needs a main-actor hop of its own in an `if` condition.
    private static func isFrontmost(_ pid: pid_t) async -> Bool {
      await frontmostApp()?.processIdentifier == pid
    }

    /// The app in front now — what a paste at focus (`insertAtFocus`, with no
    /// pinned target) is judged against.
    static func frontmostApp() async -> NSRunningApplication? {
      await MainActor.run { NSWorkspace.shared.frontmostApplication }
    }

    static func accessibilityTrusted() -> Bool {
      AXIsProcessTrusted()
    }

    /// Seconds since the user last pressed a key or clicked, anywhere. Reads the
    /// HID system state's idle counters: no permission needed (no event tap, no
    /// Input Monitoring), and only hardware input moves them — verified that our
    /// own synthesized ⌘V leaves them untouched, so a paste can't make it look
    /// like the user typed after it. Relies on every `TriggerKey` being a modifier
    /// (`flagsChanged`, not `keyDown`): a non-modifier trigger would count as input
    /// on every dictation and silently disable the same-window separator.
    static func secondsSinceHardwareInput() -> TimeInterval {
      let types: [CGEventType] = [.keyDown, .leftMouseDown, .rightMouseDown, .otherMouseDown]
      return types.map { CGEventSource.secondsSinceLastEventType(.hidSystemState, eventType: $0) }
        .min() ?? .infinity
    }

    /// The Cmd-V key-down/key-up pair on `virtualKey`, or `nil` when CoreGraphics
    /// refuses to build them. Split from `postCmdV` because only the *posting* is
    /// untestable: building an event needs no Accessibility trust, while posting
    /// one sends a live keystroke into whatever app has focus — not something
    /// `swift test` may do to the machine it runs on. So the part carrying an
    /// actual invariant (the ⌘ flag on both events and the key code, which is what
    /// makes the paste a paste) is asserted in `KeyInjectorSystemActionsTests`, and
    /// only the two `.post` calls in `SyntheticInput.post` stay covered by running
    /// the app.
    static func cmdVEvents(virtualKey: CGKeyCode = ansiV) -> (down: CGEvent, up: CGEvent)? {
      SyntheticInput.keyEvents(virtualKey: virtualKey, flags: .maskCommand)
    }

    /// Pre-warms HIToolbox's keyboard-layout lookup tables once after launch so
    /// the first paste doesn't pay the ~45 ms cold-start MainActor stall.
    public static func warmUp() async {
      _ = await pasteKey()
    }

    /// The key that types "v" under ⌘ on the user's layout (`KeyboardLayout`):
    /// the US V key is ⌘K on Dvorak and ⌘C on Turkish-F, so a hardcoded
    /// `kVK_ANSI_V` pasted nothing there and the restore then took the words
    /// back off the clipboard. Falls back to the US key.
    static func pasteKey() async -> CGKeyCode {
      await KeyboardLayout.commandKeyCode(for: "v", ansiFallback: ansiV)
    }

    /// Posts Cmd-V on `key` (`pasteKey`, resolved before the paste's cancellation
    /// gate). Returns `false` if the events couldn't be built. The real side
    /// effect (a keystroke into the focused app) is why this is the injectable
    /// seam tests replace.
    static func postCmdV(_ key: CGKeyCode) -> Bool {
      SyntheticInput.post(cmdVEvents(virtualKey: key))
    }
  }
#endif
