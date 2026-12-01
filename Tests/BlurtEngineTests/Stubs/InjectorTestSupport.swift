#if os(macOS)
  import AppKit
  import Synchronization
  import Testing

  @testable import BlurtEngine

  /// Shared fixtures for the `KeyInjector.insert` suites (the main insert suite
  /// and the fallback/cancel suite live in separate files to stay within the
  /// lint file-length budget, but drive the injector the same way).
  ///
  /// The boxes beside this file (`AsyncGate`, `StringListBox`, `ValueBox`) are
  /// classes over `Mutex` (not actors) because they're poked from synchronous
  /// `@Sendable` seams like `postPaste`; the `Mutex` makes each `Sendable`
  /// conformance compiler-checked instead of `@unchecked`-asserted.

  /// A live application to stand in as the captured paste target: one of the
  /// system's own, which run for the whole GUI session, so it can't exit between
  /// the pick and `setTarget`.
  ///
  /// It used to be the first of `NSWorkspace.shared.runningApplications`, an
  /// unordered pick. On a CI runner that can be a short-lived helper that exits
  /// before `setTarget` resolves its pid, which then comes back nil: no target, so
  /// no app identity for the same-window separator, and "a second dictation into
  /// the same window" got `"Second."` instead of `" Second."`. (The test process
  /// itself won't do: it isn't a registered app, so its pid resolves to nil too.)
  /// Every caller stubs activation, so the target only has to resolve and keep its
  /// pid — never come to the front — and the `#require` says so if it can't.
  func liveTargetApp() throws -> NSRunningApplication {
    let longLived = ["com.apple.dock", "com.apple.finder", "com.apple.loginwindow"]
    let app = longLived.lazy.compactMap { bundleID in
      NSRunningApplication.runningApplications(withBundleIdentifier: bundleID).first
    }
    .first { !$0.isTerminated }
    let pinned = try #require(app, "no long-lived system app is running")
    // What `KeyInjector.setTarget` will do with the pid: it has to come back.
    #expect(NSRunningApplication(processIdentifier: pinned.processIdentifier) != nil)
    return pinned
  }

  /// That application as the `CapturedFocus` `KeyInjector.setTarget` takes, so the
  /// insert suites pin a target the way `DictationSession` does.
  func liveTargetFocus() throws -> CapturedFocus {
    let app = try liveTargetApp()
    return CapturedFocus(pid: app.processIdentifier, processName: app.localizedName)
  }

  /// A `KeyInjector` with every seam a test doesn't name stubbed out safely, so
  /// each test passes only what it is about: no settle, a paste that posts,
  /// accessibility granted and an editable field focused, and an in-memory
  /// clipboard rather than the user's own.
  ///
  /// Activation is stubbed too. Left to `KeyInjector`'s default it is a REAL
  /// `NSRunningApplication.activate()` — a test that pinned a target once yanked
  /// the developer's foreground app, and failed spuriously whenever the target was
  /// a process whose activate() returns false (the injector then throws
  /// `.targetAppLost` for reasons unrelated to what the test checks).
  func testInjector(
    pasteSettleDuration: Duration = .zero,
    postPaste: @escaping @Sendable (CGKeyCode) -> Bool = { _ in true },
    activateTarget: @escaping @Sendable (NSRunningApplication) -> Bool = { _ in true },
    waitForTargetActivation: @escaping @Sendable (NSRunningApplication) async throws -> Bool = { _ in true },
    isAccessibilityTrusted: @escaping @Sendable () -> Bool = { true },
    hasEditableTarget: @escaping @Sendable () -> Bool = { true },
    isAXOpaqueApp: @escaping @Sendable (NSRunningApplication?) -> Bool = { _ in false },
    frontmostApp: @escaping @Sendable () async -> NSRunningApplication? = { nil },
    secondsSinceUserInput: @escaping @Sendable () -> TimeInterval = { .infinity },
    clipboard: any ClipboardAccess = FakeClipboard(string: nil)
  ) -> KeyInjector {
    KeyInjector(
      pasteSettleDuration: pasteSettleDuration,
      postPaste: postPaste,
      activateTarget: activateTarget,
      waitForTargetActivation: waitForTargetActivation,
      isAccessibilityTrusted: isAccessibilityTrusted,
      hasEditableTarget: hasEditableTarget,
      isAXOpaqueApp: isAXOpaqueApp,
      frontmostApp: frontmostApp,
      secondsSinceUserInput: secondsSinceUserInput,
      clipboard: clipboard
    )
  }

  /// A `testInjector` with `postPaste` recording each pasted string (captured
  /// after `setString`, before the deferred restore) into the returned box — for
  /// the end-to-end case that pins `insert` threading its resolution through to
  /// the paste. (The continuity rules themselves are cases of `resolveInsert` and
  /// need no injector at all.) `secondsSinceUserInput` stands in for the HID idle
  /// counters; the default reports no keyboard or mouse input ever.
  func makeRecordingInjector(
    secondsSinceUserInput: @escaping @Sendable () -> TimeInterval = { .infinity }
  ) -> (injector: KeyInjector, pasted: StringListBox) {
    let clip = FakeClipboard(string: nil)
    let pasted = StringListBox()
    let injector = testInjector(
      postPaste: { _ in
        pasted.append(clip.string)
        return true
      },
      secondsSinceUserInput: secondsSinceUserInput,
      clipboard: clip
    )
    return (injector, pasted)
  }

#endif
