#if os(macOS)
  import ApplicationServices
  import Synchronization

  /// Reads the frontmost app's focused window off the Swift cooperative pool
  /// (`BlockingIPC`) and numbers its actionable elements into an
  /// `ElementSnapshot`. Extracted from `SystemVoiceCommandPerformer` so screen
  /// traversal owns its own retry and cancellation logic.
  enum SystemScreenReader {
    final class CancelFlag: Sendable {
      private let flag = Atomic(false)

      var isCancelled: Bool { flag.load(ordering: .relaxed) }

      func cancel() { flag.store(true, ordering: .relaxed) }
    }

    private struct WindowTarget: Sendable {
      let handle: ElementSnapshot.Handle
      let appName: String?
      let pid: pid_t
      let buildsLate: Bool
    }

    static func readScreen(
      appName: String?, pid: pid_t, isChromium: Bool, isElectron: Bool, into snapshot: ElementSnapshot
    ) async -> ScreenContext {
      let justSwitchedOn = isElectron && snapshot.claimManualAccessibility(pid)
      let windowHandle: ElementSnapshot.Handle? = await BlockingIPC.run {
        let app = AXRead.app(pid)
        if justSwitchedOn {
          AXUIElementSetAttributeValue(app, "AXManualAccessibility" as CFString, kCFBooleanTrue)
        }
        guard let element = AXRead.window(of: app) else {
          snapshot.replace(pid: pid, elements: [:])
          return nil
        }
        return ElementSnapshot.Handle(element: element)
      }
      guard let windowHandle else {
        return ScreenContext(appName: appName)
      }
      let target = WindowTarget(
        handle: windowHandle, appName: appName, pid: pid, buildsLate: isChromium || justSwitchedOn
      )
      let cancelled = CancelFlag()
      return await withTaskCancellationHandler {
        await readWindow(target, into: snapshot, cancelled: cancelled)
      } onCancel: {
        cancelled.cancel()
      }
    }

    static func largest(role: String, in root: AXRead.Node, cancelled: CancelFlag? = nil) -> AXRead.Node? {
      let deadline = ContinuousClock.now.advanced(by: ScreenSnapshot.webAreaSearchBudget)
      return ScreenRead.largest(role: role, in: root) {
        ContinuousClock.now >= deadline || cancelled?.isCancelled == true
      }
    }

    private static func readWindow(
      _ target: WindowTarget, into snapshot: ElementSnapshot, cancelled: CancelFlag
    ) async -> ScreenContext {
      let webArea = await findWebArea(in: target.handle, buildsLate: target.buildsLate, cancelled: cancelled)
      guard !Task.isCancelled else {
        return ScreenContext(appName: target.appName)
      }
      if let webArea, target.buildsLate {
        for delay in ScreenSnapshot.webRetryDelays {
          let count = await BlockingIPC.run { () -> Int in
            let window = AXRead.Node(target.handle.element)
            var incomplete = false
            return ScreenRead.walkPage(
              AXRead.Node(webArea.element),
              window: window,
              shouldStop: budget(cancelled: cancelled),
              incomplete: &incomplete
            ).count
          }
          if count >= ScreenSnapshot.sparseWebArea { break }
          guard await pause(delay) else {
            return ScreenContext(appName: target.appName)
          }
        }
      }
      return await BlockingIPC.run {
        let window = AXRead.Node(target.handle.element)
        let webNode = webArea.map { AXRead.Node($0.element) }
        var pageIncomplete = false
        let page =
          webNode.map { area in
            ScreenRead.walkPage(
              area, window: window, shouldStop: budget(cancelled: cancelled), incomplete: &pageIncomplete
            )
          } ?? []
        let listing = ScreenRead.listing(
          window: window,
          webArea: webNode,
          page: (page, pageIncomplete),
          same: { CFEqual($0.element, $1.element) },
          shouldStop: budget(cancelled: cancelled)
        )
        guard !cancelled.isCancelled else {
          return ScreenContext(appName: target.appName)
        }
        return ScreenContext(
          appName: target.appName,
          windowTitle: window.string(kAXTitleAttribute),
          elements: number(listing.entries, pid: target.pid, into: snapshot),
          incomplete: listing.incomplete
        )
      }
    }

    private static func findWebArea(
      in windowHandle: ElementSnapshot.Handle, buildsLate: Bool, cancelled: CancelFlag
    ) async -> ElementSnapshot.Handle? {
      var webArea = await BlockingIPC.run {
        largest(role: "AXWebArea", in: AXRead.Node(windowHandle.element), cancelled: cancelled)
          .map { ElementSnapshot.Handle(element: $0.element) }
      }
      if buildsLate {
        for delay in ScreenSnapshot.webAreaWaits where webArea == nil {
          guard await pause(delay) else {
            return nil
          }
          webArea = await BlockingIPC.run {
            largest(role: "AXWebArea", in: AXRead.Node(windowHandle.element), cancelled: cancelled)
              .map { ElementSnapshot.Handle(element: $0.element) }
          }
        }
      }
      return webArea
    }

    private static func pause(_ delay: Duration) async -> Bool {
      do {
        try await Task.sleep(for: delay)
        return true
      } catch {
        return false
      }
    }

    private static func budget(cancelled: CancelFlag) -> () -> Bool {
      let deadline = ContinuousClock.now.advanced(by: ScreenSnapshot.readBudget)
      return { ContinuousClock.now >= deadline || cancelled.isCancelled }
    }

    private static func number(
      _ entries: [ScreenSnapshot.Entry<AXRead.Node>], pid: pid_t, into snapshot: ElementSnapshot
    ) -> [ScreenContext.Element] {
      var elements: [Int: ElementSnapshot.Handle] = [:]
      var listed: [ScreenContext.Element] = []
      for (offset, entry) in entries.enumerated() {
        let id = offset + 1
        elements[id] = ElementSnapshot.Handle(element: entry.node.element)
        listed.append(ScreenContext.Element(id: id, kind: entry.kind, label: entry.label))
      }
      snapshot.replace(pid: pid, elements: elements)
      return listed
    }
  }
#endif
