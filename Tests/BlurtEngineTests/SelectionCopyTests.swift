import Foundation
import Synchronization
import Testing

@testable import BlurtEngine

@Suite("SelectionCopy", .timeLimit(.minutes(1)))
struct SelectionCopyTests {
  private func copy(_ pasteboard: FakeCopyPasteboard, answering copied: String?) -> SelectionCopy {
    SelectionCopy(pasteboard: pasteboard, postCopy: pasteboard.answerCopy(with: copied), timeout: .milliseconds(50))
  }

  @Test("returns what the ⌘C copied and puts the user's clipboard back")
  func copiesAndRestores() async {
    let pasteboard = FakeCopyPasteboard()
    // As copied, edges included: Rewrite Selection pastes over all of it.
    let text = await copy(pasteboard, answering: "  The pre-push gate blocked it.\n").copySelection(maxCharacters: 100)
    #expect(text == "  The pre-push gate blocked it.\n")
    #expect(pasteboard.string == "user's clipboard")
  }

  @Test("nothing copied means nothing selected — the clipboard is left untouched")
  func nothingCopied() async {
    let pasteboard = FakeCopyPasteboard()
    #expect(await copy(pasteboard, answering: nil).copySelection(maxCharacters: 100) == nil)
    #expect(pasteboard.restoreCount == 0)
  }

  @Test("an unreadable clipboard can't be restored, so no copy is attempted")
  func unreadableClipboard() async {
    let pasteboard = FakeCopyPasteboard(readable: false)
    await confirmation("no ⌘C is posted", expectedCount: 0) { posted in
      let copy = SelectionCopy(
        pasteboard: pasteboard
      ) {
        posted()
        return true
      }
      #expect(await copy.copySelection(maxCharacters: 100) == nil)
    }
  }

  @Test("waits for a paste's turn, so its transcript isn't kept as the user's clipboard (issue #341)")
  func waitsOutPaste() async throws {
    let pasteboard = FakeCopyPasteboard()
    // A paste mid-settle: its transcript on the clipboard, its restore to come.
    let paste = await pasteboard.lock.acquire()
    pasteboard.ownWrite("transcript")
    let posted = Mutex(false)
    let copy = SelectionCopy(
      pasteboard: pasteboard
    ) {
      posted.withLock { $0 = true }
      return pasteboard.answerCopy(with: "selected")()
    }
    let copying = Task { await copy.copySelection(maxCharacters: 100) }
    try await Task.sleep(for: .milliseconds(50))  // wall-clock-ok: absence check: a slow runner can only make it pass
    #expect(!posted.withLock { $0 })
    // The paste's restore, then its turn ends.
    pasteboard.ownWrite("user's clipboard")
    paste.end()
    #expect(await copying.value == "selected")
    #expect(pasteboard.string == "user's clipboard")
  }

  @Test("the copied text is capped like an Accessibility read")
  func capped() async {
    let pasteboard = FakeCopyPasteboard()
    #expect(await copy(pasteboard, answering: "abcdefgh").copySelection(maxCharacters: 3) == "abc")
  }

  @Test("a clear before the write isn't mistaken for an empty copy")
  func clearThenWrite() async {
    let pasteboard = FakeCopyPasteboard()
    // Stepped, not timed: on the wall clock a loaded runner (7.6 s for a
    // sibling test) once let the 5 s timeout pass between the poll that saw the
    // clear and the one that would have seen the write, and the copy gave up.
    let clock = TestClock()
    // The app clears the clipboard (a change with no string), then writes the
    // selection a moment later.
    let copy = SelectionCopy(
      pasteboard: pasteboard,
      postCopy: {
        pasteboard.state.withLock { board in
          board.string = nil
          board.changeCount += 1
          board.lateWrite = "late copy"
        }
        return true
      },
      timeout: .seconds(5),
      clock: clock
    )
    async let copied = copy.copySelection(maxCharacters: 100)
    // One poll sees the clear, the next the write.
    for _ in 1...2 {
      await clock.waitUntilSleeping(for: .milliseconds(10))
      clock.advance(by: .milliseconds(10))
    }
    #expect(await copied == "late copy")
    #expect(pasteboard.string == "user's clipboard")
  }

  /// Steps `copy` through two 10 ms polls on `clock` and returns its result.
  private func runTwoPolls(
    of copy: SelectionCopy, on clock: TestClock
  ) async -> (text: String?, lateWatch: Task<Void, Never>?) {
    async let result = copy.copySelectionWatchingLate(maxCharacters: 100)
    for _ in 1...2 {
      await clock.waitUntilSleeping(for: .milliseconds(10))
      clock.advance(by: .milliseconds(10))
    }
    return await result
  }

  /// A copy whose ⌘C nobody answers, on a `TestClock` stepped through its
  /// 20 ms wait (two 10 ms polls), returning the late-copy watch it leaves
  /// behind.
  private func unansweredCopy(
    _ pasteboard: FakeCopyPasteboard, lateCopyWindow: Duration, clock: TestClock
  ) async throws -> Task<Void, Never> {
    let copy = SelectionCopy(
      pasteboard: pasteboard,
      postCopy: { true },
      timeout: .milliseconds(20),
      lateCopyWindow: lateCopyWindow,
      clock: clock
    )
    let (text, lateWatch) = await runTwoPolls(of: copy, on: clock)
    #expect(text == nil)
    return try #require(lateWatch)
  }

  /// Lets the late-copy watch make one poll, then waits for it to end — which
  /// it must, having seen the change, or the suite's time limit fails the test.
  private func pollOnce(_ watch: Task<Void, Never>, clock: TestClock) async {
    await clock.waitUntilSleeping(for: .milliseconds(20))
    clock.advance(by: .milliseconds(20))
    await watch.value
  }

  @Test("a copy that lands after the timeout still gets the user's clipboard back")
  func lateCopyRestored() async throws {
    let pasteboard = FakeCopyPasteboard()
    let clock = TestClock()
    // The app answers nothing in time; its copy lands once the press has given up.
    let watch = try await unansweredCopy(pasteboard, lateCopyWindow: .seconds(5), clock: clock)
    _ = pasteboard.answerCopy(with: "the highlighted text")()
    await pollOnce(watch, clock: clock)
    #expect(pasteboard.string == "user's clipboard")
  }

  @Test("The late-copy watch stays active through a quiet poll and ends exactly at the deadline")
  func lateCopyDeadline() async throws {
    let pasteboard = FakeCopyPasteboard()
    let clock = TestClock()
    let watch = try await unansweredCopy(pasteboard, lateCopyWindow: .milliseconds(40), clock: clock)
    defer { watch.cancel() }
    let done = Mutex(false)
    Task {
      await watch.value
      done.withLock { $0 = true }
    }
    // Nothing changes on either poll. The watch must keep polling until the window ends.
    for poll in 1...3 {
      try await waitUntil("late copy poll or watch completion") {
        done.withLock { $0 } || clock.sleepingFor.contains(.milliseconds(20))
      }
      if poll == 3 {
        #expect(done.withLock { $0 })
      } else {
        try #require(clock.sleepingFor.contains(.milliseconds(20)))
        clock.advance(by: .milliseconds(20))
      }
    }
  }

  @Test("a Blurt paste during the copy wait isn't read as the selection or restored over")
  func ownWriteDuringCopyWait() async {
    let pasteboard = FakeCopyPasteboard()
    let copy = SelectionCopy(
      pasteboard: pasteboard,
      postCopy: {
        pasteboard.ownWrite("an earlier dictation")
        return true
      },
      timeout: .milliseconds(200)
    )
    #expect(await copy.copySelection(maxCharacters: 100) == nil)
    #expect(pasteboard.restoreCount == 0)
    #expect(pasteboard.string == "an earlier dictation")
  }

  @Test("a paste inside the late-copy window is left alone and ends the watch")
  func lateWatchSparesOwnWrite() async throws {
    let pasteboard = FakeCopyPasteboard()
    let clock = TestClock()
    let watch = try await unansweredCopy(pasteboard, lateCopyWindow: .milliseconds(300), clock: clock)
    pasteboard.ownWrite("the dictation")
    await pollOnce(watch, clock: clock)
    // A copy after Blurt's write must not be restored either: the watch is over.
    _ = pasteboard.answerCopy(with: "the highlighted text")()
    #expect(pasteboard.restoreCount == 0)
    #expect(pasteboard.string == "the highlighted text")
  }

  @Test("the fallback runs only when AX was unreadable, never on a bare caret")
  func resolveRule() async {
    let pasteboard = FakeCopyPasteboard()
    let copy = copy(pasteboard, answering: "copied")
    #expect(await SelectionSpeaker.resolve(.text("from AX"), copy: copy) == "from AX")
    #expect(await SelectionSpeaker.resolve(.noSelection, copy: copy) == nil)
    #expect(pasteboard.changeCount == 0)
    #expect(await SelectionSpeaker.resolve(.unreadable, copy: copy) == "copied")
  }

  @Test("a copy of only zero-width characters reads as nothing selected")
  func invisibleCopy() async {
    let pasteboard = FakeCopyPasteboard()
    #expect(await copy(pasteboard, answering: "\u{200B}").copySelection(maxCharacters: 100) == nil)
    #expect(await copy(pasteboard, answering: " \n").copySelection(maxCharacters: 100) == nil)
  }

  @Test("cancelling before copy skips the ⌘C")
  func cancelledBeforeCopySkipsPostCopy() async {
    let pasteboard = FakeCopyPasteboard()
    let paste = await pasteboard.lock.acquire()
    await confirmation("no ⌘C is posted", expectedCount: 0) { posted in
      let copy = SelectionCopy(pasteboard: pasteboard) {
        posted()
        return true
      }
      let copying = Task { await copy.copySelection(maxCharacters: 100) }
      copying.cancel()
      paste.end()
      #expect(await copying.value == nil)
    }
  }

  @Test("a non-text ⌘C answer restores immediately without starting a late-copy watch (issue #816)")
  func nonTextAnswerSkipsLateWatch() async {
    let pasteboard = FakeCopyPasteboard()
    let clock = TestClock()
    let copy = SelectionCopy(
      pasteboard: pasteboard,
      postCopy: {
        pasteboard.state.withLock { board in
          board.string = nil
          board.changeCount += 1
        }
        return true
      },
      timeout: .milliseconds(20),
      lateCopyWindow: .seconds(5),
      clock: clock
    )
    let (text, lateWatch) = await runTwoPolls(of: copy, on: clock)
    #expect(text == nil)
    #expect(lateWatch == nil)
    #expect(pasteboard.restoreCount == 1)
    #expect(pasteboard.string == "user's clipboard")
  }

  @Test("cancelling copySelection or its late-copy watch exits instead of spinning on the clock")
  func cancellationExitsImmediately() async throws {
    let pasteboard = FakeCopyPasteboard()
    let clock = TestClock()
    let copy = SelectionCopy(
      pasteboard: pasteboard,
      postCopy: { true },
      timeout: .seconds(5),
      lateCopyWindow: .seconds(5),
      clock: clock
    )
    let copying = Task { await copy.copySelectionWatchingLate(maxCharacters: 100) }
    await clock.waitUntilSleeping(for: .milliseconds(10))
    copying.cancel()
    let (text, lateWatch) = await copying.value
    #expect(text == nil)
    let watch = try #require(lateWatch)
    await clock.waitUntilSleeping(for: .milliseconds(20))
    watch.cancel()
    await watch.value
  }
}
