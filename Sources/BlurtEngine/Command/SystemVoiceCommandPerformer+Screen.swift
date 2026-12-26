#if os(macOS)
  import AppKit
  import ApplicationServices
  import CoreGraphics

  extension SystemVoiceCommandPerformer {
    static let enhancedUserInterface = "AXEnhancedUserInterface"

    /// How long a press gets to show before it's taken as ignored.
    static let pressSettle: Duration = .milliseconds(250)

    /// Turns on a Chromium browser's page tree for the command about to be
    /// spoken, so its ~2 s build runs while the user talks. Cleared at the
    /// command's end (`endEnhancedInterface`), or after
    /// `ScreenSnapshot.enhancedInterfaceLinger` if the press asked nothing:
    /// the flag also slows window managers' moves and resizes, so it stays on
    /// no longer than a command needs. Left alone when it was already on.
    static func beginEnhancedInterface(pid: pid_t, bundleID: String?, in owner: EnhancedInterface) {
      guard BrowserCatalog.isChromium(bundleID) else {
        return
      }
      let app = AXRead.app(pid)
      guard owner.owns(pid) || AXRead.bool(app, enhancedUserInterface) != true else {
        return
      }
      AXUIElementSetAttributeValue(app, enhancedUserInterface as CFString, kCFBooleanTrue)
      let (previous, generation) = owner.claim(pid)
      if let previous { clearEnhancedInterface(previous) }
      Task {
        try? await Task.sleep(for: ScreenSnapshot.enhancedInterfaceLinger)
        if let released = owner.release(generation: generation) {
          await BlockingIPC.run { clearEnhancedInterface(released) }
        }
      }
    }

    static func endEnhancedInterface(in owner: EnhancedInterface) {
      if let pid = owner.release() { clearEnhancedInterface(pid) }
    }

    private static func clearEnhancedInterface(_ pid: pid_t) {
      AXUIElementSetAttributeValue(
        AXRead.app(pid), enhancedUserInterface as CFString, kCFBooleanFalse
      )
    }

    // MARK: - Acting on an element

    /// Presses the listed element, or puts the cursor in it (`focus`).
    /// Refused when the app in front isn't the one the snapshot read.
    static func act(on id: Int, in snapshot: ElementSnapshot, focus: Bool) async throws -> String {
      let pid = await frontmostPID()
      let handle = try snapshot.element(id, pid: pid)
      return focus ? try await self.focus(handle, pid: pid) : try await press(handle, pid: pid)
    }

    /// `AXPress`, then a real click at its centre when the element refuses
    /// the press (a web element exposed with no action) — and, in Chromium
    /// and Electron (`checksPress`), when the press reports success but
    /// nothing changed (`PressFingerprint`): Chrome answers success for a
    /// press its page ignored. Owner-directed (2026-11-03), knowing the cost
    /// there: a control that worked without changing anything Blurt can see
    /// — a Send whose window stays put — is pressed twice. Refused, either
    /// way, when its label marks it as destructive.
    static func press(_ handle: ElementSnapshot.Handle, pid: pid_t?) async throws -> String {
      try await BlockingIPC.tryRun { try refuseIfDestructive(AXRead.Node(handle.element)) }
      return try await checked(
        "AXPress",
        handle: handle,
        pid: pid
      ) { AXUIElementPerformAction(handle.element, kAXPressAction as CFString) == .success }
    }

    /// `ElementActions.press` with this app's reads on `BlockingIPC`: the
    /// fingerprint only where a success can't be trusted (`checksPress`).
    static func checked(
      _ action: String,
      handle: ElementSnapshot.Handle,
      pid: pid_t?,
      always: Bool = false,
      press: @escaping @Sendable () -> Bool
    ) async throws -> String {
      let checks = await checksPress(pid)
      let verify = always || checks
      let read: () async -> PressFingerprint = {
        await BlockingIPC.run { fingerprint(of: AXRead.Node(handle.element), pid: pid) }
      }
      return try await ElementActions.press(
        action,
        fingerprint: verify ? read : nil,
        press: { await BlockingIPC.run(press) },
        settle: { try await Task.sleep(for: pressSettle) },
        click: { try await click(handle, pid: pid) }
      )
    }

    /// Whether an action's success needs checking for: Chromium browsers and
    /// Electron apps, whose web content can answer success and do nothing.
    static func checksPress(_ pid: pid_t?) async -> Bool {
      await MainActor.run {
        guard let app = pid.flatMap(NSRunningApplication.init(processIdentifier:)) else {
          return false
        }
        return BrowserCatalog.isChromium(app.bundleIdentifier)
          || FocusCapture.isElectronBundle(app.bundleURL)
      }
    }

    /// Every Accessibility action Blurt performs on an element on screen — a
    /// menu item's press, a step, a context menu — goes through here, or
    /// through `press` and `click`, which check the same way: refused when the
    /// element's name marks it as destructive.
    static func performAction(_ action: String, on node: AXRead.Node) throws -> AXError {
      try refuseIfDestructive(node)
      return AXUIElementPerformAction(node.element, action as CFString)
    }

    /// Refuses an element whose name marks it as destructive (`DestructiveGuard`).
    static func refuseIfDestructive(_ node: AXRead.Node) throws {
      let labels = ScreenRead.names(node)
      guard !labels.contains(where: DestructiveGuard.isDestructive(label:)) else {
        throw VoiceCommandError.refused("press \(labels.first ?? "that")")
      }
    }

    /// Refuses a step on an element whose role isn't one it acts on
    /// (`ScreenSnapshot.textEntryRoles` for a focus, `selectableRoles`,
    /// `adjustableRoles`) before it could fall back to a click on, say, a
    /// button. Answers the role it read — empty when the app didn't answer
    /// in time (Mail, just launched, 2026-11-04): the plan was already held
    /// to the kind the element was listed under, so that's trusted rather
    /// than the step refused over a read that timed out.
    @discardableResult
    static func require(_ node: AXRead.Node, roleIn roles: Set<String>, for step: String, what: String) throws -> String
    {
      guard let role = node.role else {
        return ""
      }
      guard roles.contains(role) else { throw VoiceCommandError.couldNotPerform("\(step) that: it isn't \(what)") }
      return role
    }

    /// What a press that worked would most likely change, read the same way
    /// before and after it.
    private static func fingerprint(of node: AXRead.Node, pid: pid_t?) -> PressFingerprint {
      let app = pid.map(AXRead.app)
      let focused = app.flatMap { AXRead.element($0, kAXFocusedUIElementAttribute) }
      let window = app.flatMap { AXRead.element($0, kAXFocusedWindowAttribute) }
      return PressFingerprint(
        focusedElement: focused.map { Int(bitPattern: CFHash($0)) },
        windowTitle: window.flatMap { AXRead.string($0, kAXTitleAttribute) },
        value: AXRead.string(node.element, kAXValueAttribute),
        onScreen: node.frame != nil,
        focusOnTarget: focused.map { isWithin($0, node.element) } ?? false,
        expanded: AXRead.bool(node.element, "AXExpanded")
      )
    }

    /// Whether a window owned by `owner` is `pid`'s own: its own, or an
    /// Open or Save panel AppKit draws for it from a service process — a
    /// sandboxed app's panels are owned there, not by the app.
    static func isOwn(_ owner: Int, of pid: pid_t) -> Bool {
      owner == Int(pid)
        || NSRunningApplication(processIdentifier: pid_t(owner))?.bundleIdentifier?.hasPrefix("com.apple.appkit.xpc.")
          == true
    }

    /// Whether `element` is `target` or sits a few levels inside it: the
    /// row's inner group can be what takes the focus.
    private static func isWithin(_ element: AXUIElement, _ target: AXUIElement) -> Bool {
      var current: AXUIElement? = element
      for _ in 0..<4 {
        guard let level = current else {
          return false
        }
        if CFEqual(level, target) {
          return true
        }
        current = AXRead.element(level, kAXParentAttribute)
      }
      return false
    }

    /// Focus through Accessibility, checked: if the app's focused element
    /// isn't the field afterwards (a web input can take the attribute and
    /// ignore it), a click puts the cursor there instead. Then a single-line
    /// field's contents are selected — but only once it's confirmed focused,
    /// since a selection lands wherever the cursor is.
    private static func focus(_ handle: ElementSnapshot.Handle, pid: pid_t?) async throws -> String {
      let role: String? = try await BlockingIPC.tryRun {
        let node = AXRead.Node(handle.element)
        // A search field shown as its button (Finder's): pressing it opens the field, focused.
        if node.role == kAXButtonRole, node.subrole == "AXSearchField" {
          return nil
        }
        return try require(node, roleIn: ScreenSnapshot.textEntryRoles, for: "focus", what: "a text field")
      }
      guard let role else {
        return try await press(handle, pid: pid) + "; a search button, opened"
      }
      return try await ElementActions.focus(
        singleLine: ScreenSnapshot.singleLineEntryRoles.contains(role),
        setFocus: {
          await BlockingIPC.run {
            _ = AXUIElementSetAttributeValue(handle.element, kAXFocusedAttribute as CFString, kCFBooleanTrue)
          }
          try await Task.sleep(for: .milliseconds(100))
        },
        isFocused: { await BlockingIPC.run { isFocused(handle.element, pid: pid) } },
        click: { try await click(handle, pid: pid) },
        selectAll: { await BlockingIPC.run { selectAll(handle.element) } }
      )
    }

    private static func isFocused(_ element: AXUIElement, pid: pid_t?) -> Bool {
      guard let focused = pid.flatMap({ AXRead.element(AXRead.app($0), kAXFocusedUIElementAttribute) }) else {
        return false
      }
      return CFEqual(focused, element)
    }

    /// Selects a focused single-line field's whole contents, as tabbing into a
    /// field or clicking into Chrome's address bar does: a typed step then
    /// replaces what's there — a URL, a search — rather than landing in the
    /// middle of it, where the cursor a focus leaves can be (measured in
    /// Chrome's address bar, 2026-11-03). By the field's length
    /// (`AXNumberOfCharacters`), never its text. A field that won't take a
    /// range keeps its cursor: no ⌘A, which would select whatever has focus.
    private static func selectAll(_ field: AXUIElement) -> String {
      guard let count = AXRead.value(field, kAXNumberOfCharactersAttribute) as? Int else {
        return "no character count, nothing selected"
      }
      var range = CFRange(location: 0, length: count)
      guard let value = unsafe AXValueCreate(.cfRange, &range),
        AXUIElementSetAttributeValue(field, kAXSelectedTextRangeAttribute as CFString, value) == .success
      else {
        return "selection refused, cursor kept"
      }
      return "selected \(count) characters"
    }

    /// A left click at the element's centre, scrolled into view first, posted
    /// as the HID events a mouse sends; the pointer goes back where it was.
    /// Only with the snapshot's app still in front and the centre inside the
    /// element's window (`ScreenSnapshot.clickPoint`), and never on a
    /// destructive element.
    static func click(_ handle: ElementSnapshot.Handle, pid: pid_t?) async throws {
      let point: CGPoint = try await BlockingIPC.tryRun {
        let node = AXRead.Node(handle.element)
        try refuseIfDestructive(node)
        AXUIElementPerformAction(node.element, "AXScrollToVisible" as CFString)
        // Read again: scrolling into view moved it.
        guard let frame = AXRead.frame(node.element),
          let window = AXRead.element(node.element, kAXWindowAttribute), let bounds = AXRead.frame(window),
          let target = ScreenSnapshot.clickPoint(frame, within: bounds)
        else { throw VoiceCommandError.elementGone }
        return target
      }
      let front = await frontmostPID()
      guard let pid, front == pid else { throw VoiceCommandError.screenChanged }
      // And its window must be the one on top there: in front isn't enough
      // while another app's window still covers the spot.
      let owns = await BlockingIPC.run {
        WindowOrder.owner(at: point, in: onScreenWindows()).map { isOwn($0, of: pid) } ?? false
      }
      guard owns else {
        throw VoiceCommandError.screenChanged
      }
      try await withPointer(at: point) {
        for type in [CGEventType.leftMouseDown, .leftMouseUp] {
          guard
            let event = CGEvent(mouseEventSource: nil, mouseType: type, mouseCursorPosition: point, mouseButton: .left)
          else { throw VoiceCommandError.couldNotPerform("click there") }
          event.post(tap: .cghidEventTap)
        }
      }
    }
  }
#endif
