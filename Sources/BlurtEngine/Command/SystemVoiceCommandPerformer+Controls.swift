#if os(macOS)
  import AppKit
  import ApplicationServices
  import CoreGraphics

  // The steps that adjust a listed control or scroll: everything a hand on
  // the trackpad does to an element besides pressing it.
  extension SystemVoiceCommandPerformer {
    private enum ScrollOutcome: Sendable {
      case done(String)
      case wheel(CGPoint)
    }

    static func adjust(_ step: VoiceCommandStep, in snapshot: ElementSnapshot) async throws -> String? {
      let pid = await frontmostPID()
      guard let id = step.elementID else {
        return nil
      }
      let handle = try snapshot.element(id, pid: pid)
      switch step {
      case .setValue, .increment, .decrement:
        try await BlockingIPC.tryRun {
          let node = AXRead.Node(handle.element)
          // A value a control holds, never text a field holds.
          try require(node, roleIn: ScreenSnapshot.adjustableRoles, for: "change", what: "a slider or a stepper")
          try change(node, by: step)
        }

      case .showMenu:
        try await BlockingIPC.tryRun {
          guard try performAction(kAXShowMenuAction, on: AXRead.Node(handle.element)) == .success else {
            throw VoiceCommandError.couldNotPerform("open that menu")
          }
        }

      case .select:
        let shouldPress: Bool = try await BlockingIPC.tryRun {
          let node = AXRead.Node(handle.element)
          // Something listed that isn't a row (a clickable group, a cell's
          // text): what "select it" means there is a click, so it's pressed.
          if let role = node.role, !ScreenSnapshot.selectableRoles.contains(role) {
            return true
          }
          try refuseIfDestructive(node)
          return false
        }
        if shouldPress {
          return try await press(handle, pid: pid)
        }
        // A row that won't take the attribute (a web list) takes a click; so
        // does one that takes it and opens nothing — Slack's, VS Code's, and
        // the Finder sidebar's, in any app: selecting twice does no harm.
        return try await checked(
          "AXSelected",
          handle: handle,
          pid: pid,
          always: true
        ) {
          AXUIElementSetAttributeValue(handle.element, kAXSelectedAttribute as CFString, kCFBooleanTrue) == .success
        }

      default:
        break
      }
      return nil
    }

    /// Sets a slider or stepper to a value, or steps it one notch.
    private static func change(_ node: AXRead.Node, by step: VoiceCommandStep) throws {
      if case .setValue(_, let value) = step {
        guard let number = Double(value),
          AXUIElementSetAttributeValue(node.element, kAXValueAttribute as CFString, number as CFNumber) == .success
        else { throw VoiceCommandError.couldNotPerform("set that to \(value)") }
        return
      }
      let action = if case .increment = step { kAXIncrementAction } else { kAXDecrementAction }
      guard try performAction(action, on: node) == .success else { throw VoiceCommandError.elementGone }
    }

    /// A page up, down, left or right, or to the top or the bottom: the
    /// scroll area holding the listed element, else the window's largest. Its
    /// own page action (or for an end, its scroll bar) first, then a
    /// scroll-wheel event over its centre for an area that has neither.
    static func scroll(
      _ direction: ScrollDirection, element id: Int?, in snapshot: ElementSnapshot
    ) async throws -> String {
      let pid = await frontmostPID()
      let target = try id.map { try snapshot.element($0, pid: pid) }
      let outcome = try await BlockingIPC.tryRun { try resolveScroll(direction, pid: pid, target: target) }
      switch outcome {
      case .done(let how):
        return how

      case .wheel(let centre):
        let lines = direction.wheelLines
        guard
          let event = CGEvent(
            scrollWheelEvent2Source: nil,
            units: .line,
            wheelCount: 2,
            wheel1: lines.vertical,
            wheel2: lines.horizontal,
            wheel3: 0
          )
        else { throw VoiceCommandError.couldNotPerform("scroll") }
        try await withPointer(at: centre) { event.post(tap: .cghidEventTap) }
        return direction.pageAction == nil ? "scroll wheel: no scroll bar" : "scroll wheel: no page action"
      }
    }

    private static func resolveScroll(
      _ direction: ScrollDirection, pid: pid_t?, target: ElementSnapshot.Handle?
    ) throws -> ScrollOutcome {
      let area: AXUIElement?
      if let target {
        area = scrollArea(around: AXRead.Node(target.element))
      } else {
        // The window's largest scroll area, else its page — an Electron app's
        // web content scrolls with none (Claude, 2026-11-04) — else the window.
        area = pid.map(AXRead.app).flatMap(AXRead.window).map { window in
          let node = AXRead.Node(window)
          return SystemScreenReader.largest(role: kAXScrollAreaRole, in: node)?.element
            ?? SystemScreenReader.largest(role: "AXWebArea", in: node)?.element ?? window
        }
      }
      guard let area else { throw VoiceCommandError.couldNotPerform("find anything to scroll") }
      if let action = direction.pageAction, AXUIElementPerformAction(area, action as CFString) == .success {
        return .done("page action")
      }
      // An end: the scroll bar's own value, as dragging its thumb all the way.
      if let end = direction.scrollBarValue, let bar = AXRead.element(area, kAXVerticalScrollBarAttribute),
        AXUIElementSetAttributeValue(bar, kAXValueAttribute as CFString, end as CFNumber) == .success
      {
        return .done("scroll bar")
      }
      guard let frame = AXRead.frame(area) else { throw VoiceCommandError.couldNotPerform("scroll") }
      // A wheel event scrolls what's under the pointer: only if that's this app's window.
      let centre = CGPoint(x: frame.midX, y: frame.midY)
      guard let pid, let owner = WindowOrder.owner(at: centre, in: onScreenWindows()), isOwn(owner, of: pid) else {
        throw VoiceCommandError.screenChanged
      }
      return .wheel(centre)
    }

    /// The nearest scroll area at or above `node`: each level's role and
    /// parent in one round trip (`AXRead.Node`), within `ScreenSnapshot.readBudget`.
    private static func scrollArea(around node: AXRead.Node) -> AXUIElement? {
      let deadline = ContinuousClock.now.advanced(by: ScreenSnapshot.readBudget)
      var current: AXRead.Node? = node
      for _ in 0..<40 where ContinuousClock.now < deadline {
        guard let level = current else {
          return nil
        }
        if level.role == kAXScrollAreaRole {
          return level.element
        }
        current = level.element(kAXParentAttribute).map { AXRead.Node($0) }
      }
      return nil
    }
  }
#endif
