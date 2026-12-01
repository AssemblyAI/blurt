#if os(macOS)
  import Testing

  @testable import BlurtEngine

  @Suite("Queued paste target identity")
  struct KeyInjectorQueuedTargetTests {
    @Test("a queued insert keeps its original target", arguments: [false, true])
    func queuedTargetIsPinned(hadTarget: Bool) async throws {
      let clip = FakeClipboard(string: "original")
      let turn = await clip.lock.acquire()
      defer { turn.end() }
      let activated = ValueBox(false)
      let injector = KeyInjector(
        pasteSettleDuration: .zero,
        postPaste: { _ in true },
        activateTarget: { _ in
          activated.value = true
          return true
        },
        clipboard: clip
      )
      let focus = try liveTargetFocus()
      await injector.setTarget(hadTarget ? focus : nil)
      let paste = Task {
        try await injector.insert("queued", after: nil, windowTitle: nil, security: .ordinary)
      }
      // The held clipboard turn keeps the paste queued. Once its chain link
      // exists, change the target as a subsequent dictation would.
      try await waitUntil("paste queued") { await injector.pendingSettle != nil }
      await injector.setTarget(hadTarget ? nil : focus)
      turn.end()
      try await paste.value
      await injector.pendingSettle?.value
      #expect(activated.value == hadTarget)
      #expect(clip.string == "original")
    }
  }
#endif
