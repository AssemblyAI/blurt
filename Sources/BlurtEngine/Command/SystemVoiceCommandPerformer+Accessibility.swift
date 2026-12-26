#if os(macOS)
  import AppKit
  import ApplicationServices
  import CoreGraphics

  // The steps carried out through Accessibility: raising an app, pressing a
  // button in its window, choosing an item from its menus. All on the trust
  // the paste already has; nothing here needs Screen Recording.
  extension SystemVoiceCommandPerformer {
    /// How long a page's menu gets to open before its items are looked for.
    static let pageMenuOpens: Duration = .milliseconds(400)

    /// The roles a page's menus are made of.
    private static let pageMenuRoles: Set<String> = ["AXMenuItem", "AXMenuBarItem", "AXMenuButton"]

    /// Makes `pid` the frontmost app through its Accessibility element, as
    /// clicking its Dock icon would. Not gated by cooperative activation, which
    /// is what drops `activate()` from an app that isn't active itself.
    /// Runs off `@MainActor` (through `BlockingIPC`) so a slow app cannot stall
    /// the main thread during the 100 ms poll loop.
    static func raise(_ pid: pid_t) {
      AXUIElementSetAttributeValue(AXRead.app(pid), kAXFrontmostAttribute as CFString, kCFBooleanTrue)
    }

    /// Whether `pid` is really in front, and not only on its way (after
    /// Peekaboo's `isVerifiedApplicationActivation`): the frontmost app and —
    /// when it has a window on screen — owning the topmost one.
    /// `frontmostApplication` flips before the window comes up, and a shortcut
    /// sent in that gap lands in the window still on top. Not `isActive`:
    /// `NSRunningApplication` caches it, and a running Slack failed a command
    /// on it (2026-11-03) that the same checks without it pass in 0.3 s.
    static func isVerifiedFrontmost(_ pid: pid_t) async -> Bool {
      guard await isFrontmost(pid) else {
        return false
      }
      let windows = await BlockingIPC.run { onScreenWindows() }
      return WindowOrder.isFrontmost(Int(pid), in: windows)
    }

    /// The on-screen windows front to back, each with its owner, layer and
    /// bounds (`WindowOrder`).
    static func onScreenWindows() -> [WindowOrder.Window] {
      let info = CGWindowListCopyWindowInfo([.optionOnScreenOnly, .excludeDesktopElements], kCGNullWindowID)
      return (info as? [[String: Any]] ?? []).map { window in
        let bounds = (window[kCGWindowBounds as String] as? [String: Any])
          .flatMap { CGRect(dictionaryRepresentation: $0 as CFDictionary) }
        return WindowOrder.Window(
          owner: window[kCGWindowOwnerPID as String] as? Int ?? -1,
          layer: window[kCGWindowLayer as String] as? Int ?? -1,
          bounds: bounds ?? .null
        )
      }
    }

    @MainActor
    static func isFrontmost(_ pid: pid_t) -> Bool {
      NSWorkspace.shared.frontmostApplication?.processIdentifier == pid
    }

    /// Presses the element named `name` in the frontmost app's focused window
    /// (`ElementSearch` over its Accessibility tree). On `BlockingIPC`: each
    /// read is a round trip to the app, and a busy window takes thousands.
    static func pressButton(_ name: String) async throws -> String {
      guard let pid = await frontmostPID(),
        let target = await BlockingIPC.run({ () -> ElementSnapshot.Handle? in
          let app = AXRead.app(pid)
          guard let window = AXRead.window(of: app), let found = searchBounded(name, in: window) else {
            return nil
          }
          return ElementSnapshot.Handle(element: found)
        })
      else { throw VoiceCommandError.buttonNotFound(name) }
      return try await press(target, pid: pid)
    }

    /// Chooses the menu item at `path`: the frontmost app's menu bar first,
    /// else a web app's own menus in the page (Google Docs' File, Edit,
    /// Insert and Format, which Chrome's menu bar doesn't have).
    static func chooseMenuItem(_ path: [String]) async throws -> String? {
      do {
        try await chooseMenuBarItem(path)
        return nil
      } catch VoiceCommandError.menuItemNotFound {
        return try await choosePageMenuItem(path)
      }
    }

    /// A web app's menus, each title pressed in turn in the window — a menu
    /// bar item, then each submenu — the menu it opens given a beat to show.
    /// A title the open menu lacks closes it (escape) before failing.
    private static func choosePageMenuItem(_ path: [String]) async throws -> String {
      guard let pid = await frontmostPID() else {
        throw VoiceCommandError.menuItemNotFound(path)
      }
      for (index, title) in path.enumerated() {
        let item = await BlockingIPC.run { () -> ElementSnapshot.Handle? in
          let app = AXRead.app(pid)
          guard let window = AXRead.window(of: app), let found = searchMenu(title, in: window) else {
            return nil
          }
          return ElementSnapshot.Handle(element: found)
        }
        guard let item else {
          if index > 0, let escape = KeyChord("escape") {
            _ = SyntheticInput.post(events(for: escape, keyCode: await keyCode(for: escape)))
          }
          throw VoiceCommandError.menuItemNotFound(path)
        }
        _ = try await press(item, pid: pid)
        try await Task.sleep(for: pageMenuOpens)
      }
      return "page menu"
    }

    /// `searchBounded` among a page's menu items only: "Format" is the menu,
    /// never a toolbar button that mentions it.
    private static func searchMenu(_ name: String, in window: AXUIElement) -> AXUIElement? {
      searchBounded(name, in: window) { $0.role.map(pageMenuRoles.contains) == true && $0.frame != nil }
    }

    /// The frontmost app's menu item at `path`, from the menu-bar title down
    /// (Hammerspoon's `selectMenuItem`, MIT): an item is pressed without its
    /// menu being opened, so nothing flashes on screen.
    private static func chooseMenuBarItem(_ path: [String]) async throws {
      guard let pid = await frontmostPID() else {
        throw VoiceCommandError.menuItemNotFound(path)
      }
      try await BlockingIPC.tryRun {
        let app = AXRead.app(pid)
        guard let bar = AXRead.element(app, kAXMenuBarAttribute) else {
          throw VoiceCommandError.menuItemNotFound(path)
        }
        // Each entry's role and title come in one round trip (`Node`).
        let entries: (AXRead.Node) -> [AXRead.Node] = { menu in
          menu.children.flatMap { $0.role == kAXMenuRole ? $0.children : [$0] }
        }
        let title: (AXRead.Node) -> String? = { $0.string(kAXTitleAttribute) }
        let item: AXRead.Node
        do {
          item = try ElementActions.menuItem(path, from: AXRead.Node(bar), entries: entries, title: title)
        } catch VoiceCommandError.menuItemNotFound {
          // The path wrong, its last title right: that item, wherever it is.
          let deadline = ContinuousClock.now.advanced(by: ScreenSnapshot.readBudget)
          guard let last = path.last,
            let found = try ElementActions.menuItem(
              named: last,
              from: AXRead.Node(bar),
              entries: entries,
              title: title,
              shouldStop: { ContinuousClock.now >= deadline }
            )
          else { throw VoiceCommandError.menuItemNotFound(path) }
          item = found
        }
        // A dimmed item is one the app would ignore: say so rather than "Done".
        // Its enabled state and labels come from the node already read.
        guard item.attribute(kAXEnabledAttribute) as? Bool != false,
          try performAction(kAXPressAction, on: item) == .success
        else { throw VoiceCommandError.couldNotPerform("choose \(path.joined(separator: " › "))") }
      }
    }

    /// `ElementSearch` over the window within `ScreenSnapshot.readBudget`: in a
    /// slow app (Music, ~15 ms a call) a search of every node runs for minutes.
    /// `pressable` says which nodes count as targets: anything pressable, unless
    /// a caller narrows it (`searchMenu`).
    private static func searchBounded(
      _ name: String,
      in window: AXUIElement,
      pressable: @escaping (AXRead.Node) -> Bool = { AXRead.isPressable($0.element) }
    ) -> AXUIElement? {
      let deadline = ContinuousClock.now.advanced(by: ScreenSnapshot.readBudget)
      let labels: (AXRead.Node) -> [String] = { ScreenRead.labels($0) }
      return ElementSearch.best(
        named: name,
        from: AXRead.Node(window),
        children: \.children,
        labels: labels,
        pressable: pressable
      ) { ContinuousClock.now >= deadline }?.element
    }

    /// The frontmost app's pid, read on the main actor where `NSWorkspace` lives.
    static func frontmostPID() async -> pid_t? {
      await MainActor.run { NSWorkspace.shared.frontmostApplication?.processIdentifier }
    }

    /// Runs `body` with the pointer at `point`, then puts it back: a synthesized
    /// click or wheel event goes to what's under the pointer, and the user's
    /// pointer shouldn't stay where Blurt left it.
    static func withPointer(at point: CGPoint, _ body: () throws -> Void) async throws {
      try await ElementActions.withPointer(
        at: point,
        home: CGEvent(source: nil)?.location,
        warp: { CGWarpMouseCursorPosition($0) },
        beat: { try await Task.sleep(for: .milliseconds(50)) },
        body
      )
    }
  }
#endif
