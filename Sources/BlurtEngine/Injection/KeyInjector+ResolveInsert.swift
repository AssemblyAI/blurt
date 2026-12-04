#if os(macOS)
  import Foundation

  // The paste's continuity decision, apart from the actor's orchestration
  // (`KeyInjector.swift`): a pure function with no actor state, and the two
  // value types it reads and returns.
  extension KeyInjector {
    /// Identifies a window by its app's pid plus its title — a pid alone isn't
    /// enough (one browser process hosts many unrelated tabs/documents), and a
    /// title alone isn't stable across apps, so both travel together as one
    /// value rather than two optionals that would have to stay in sync by hand.
    /// Title equality is itself a heuristic, not a strict identity check (two
    /// tabs can coincidentally share a title, or a title can change mid-session
    /// for reasons unrelated to the document, e.g. an unsaved-changes marker);
    /// accepted here because the safe failure mode is just a missing separator.
    ///
    /// Internal rather than private so `resolveInsert` — the pure form of the
    /// decision it feeds — can be driven from tests with plain pids and titles.
    struct WindowIdentity: Equatable {
      let pid: pid_t
      let title: String

      // Hand-written rather than synthesized: Periphery's static analysis can't
      // see through a compiler-synthesized `==`, so it flags `pid`/`title` as
      // assigned-but-unused. Spelling out the comparison gives it a real usage
      // site to index.
      static func == (lhs: Self, rhs: Self) -> Bool {
        lhs.pid == rhs.pid && lhs.title == rhs.title
      }
    }

    /// What one insert resolves to before anything is activated or pasted: the
    /// exact text to write (any leading separator included) and the window
    /// identity to remember it against. Fed straight back in as the next insert's
    /// `lastInserted` — a resolution and the memory it becomes are the same pair,
    /// so there is one type for both.
    struct ResolvedInsert: Equatable {
      let text: String
      let window: WindowIdentity?
    }

    /// Both of `performInsert`'s continuity decisions, as one pure function taking
    /// the paste target as a plain pid rather than an `NSRunningApplication`:
    /// which text to write, and which window to remember writing it into.
    ///
    /// A pid is all the decision ever needed. Computed inline in `performInsert`,
    /// it could only be reached through a full `insert`, so its four cases were
    /// covered by scraping `NSWorkspace` for live processes — one case required
    /// the host to be running two — which activated the developer's foreground app
    /// and failed whenever the unordered pick landed on a background-only process.
    /// Here the same cases are plain values, and `insert` keeps one end-to-end test
    /// for the wiring.
    static func resolveInsert(
      text: String,
      priorText: String?,
      windowTitle: String?,
      targetPID: pid_t?,
      lastInserted: ResolvedInsert?
    ) -> ResolvedInsert {
      let currentWindow = targetPID.flatMap { pid in
        windowTitle.map { WindowIdentity(pid: pid, title: $0) }
      }
      // `currentWindow.map { ... } ?? false` rather than `currentWindow == lastInserted?.window`:
      // both sides being nil (nothing readable this time, nothing pasted last time)
      // must not count as a match.
      let sameWindow = currentWindow.map { $0 == lastInserted?.window } ?? false
      let basis = InsertionSeparator.basis(
        priorText: priorText, lastInserted: lastInserted?.text, sameWindow: sameWindow
      )
      return ResolvedInsert(text: InsertionSeparator.withLeadingSeparator(text, after: basis), window: currentWindow)
    }
  }
#endif
