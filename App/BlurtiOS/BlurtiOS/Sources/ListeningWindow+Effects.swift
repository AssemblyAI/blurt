import BlurtiOSCore
import Foundation

// MARK: - Carrying out what the machine asks
//
// Startup reports its result to the loop. All other effects run in order,
// including tearing down a live window before reopening it.

extension ListeningWindow {
  /// What the loop takes: the machine's events, and the heartbeat's turn.
  enum Input: Sendable {
    case event(Machine.Event)
    case startup(Machine.Generation, Result<Void, any Error>)
    case drained
    case heartbeat
  }

  static func deactivate(_ audioSession: any AudioSessionControlling) async {
    do {
      try await audioSession.deactivate()
    } catch {
      Self.log.error("audio session deactivation failed: \(error.localizedDescription, privacy: .public)")
    }
  }

  func run(_ effects: [Machine.Effect]) async {
    for effect in effects { await perform(effect) }
  }

  /// The work — the source, the session, the dictation — awaited; the rest at once.
  private func perform(_ effect: Machine.Effect) async {
    switch effect {
    case .openSource(let generation):
      openSource(generation)

    case .abortOpening(let generation):
      abortOpening()
      if case .closing = machine.state { feed(.closed(generation)) }

    case let .tryResume(generation, mayStart):
      await tryResume(generation, mayStart: mayStart)

    case .endUtterance(let keepWords):
      await onEndingUtterance?(keepWords)

    case .closeSource(let generation):
      await closeSource(generation)

    case .deactivateSession(let skipIfInterrupted):
      await deactivateSession(skipIfInterrupted: skipIfInterrupted)

    case .scheduleExpiry, .cancelExpiry, .beginBackgroundTask, .endBackgroundTask, .publish, .log:
      keep(effect)
    }
  }

  /// The timers, the background task, the record and the log: no work to wait on.
  private func keep(_ effect: Machine.Effect) {
    switch effect {
    case let .scheduleExpiry(date, generation):
      scheduleExpiry(date, generation)

    case .cancelExpiry:
      cancelExpiry()

    case .beginBackgroundTask:
      backgroundTasks.begin(Self.interruptionTask)

    case .endBackgroundTask:
      backgroundTasks.end(Self.interruptionTask)

    case .publish(let record):
      publish(record)

    case .log(let line):
      Self.log.notice("\(line, privacy: .public)")

    case .abortOpening, .openSource, .tryResume, .endUtterance, .closeSource, .deactivateSession:
      break
    }
  }

  // MARK: The audio session

  /// Left active when the window was interrupted: deactivating during a call
  /// throws, and the interruption's end hands the session back anyway.
  private func deactivateSession(skipIfInterrupted: Bool) async {
    if skipIfInterrupted, sessionInterrupted {
      Self.log.notice("audio session left active through the interruption")
      return
    }
    await Self.deactivate(audioSession)
  }

  // MARK: The source

  func takeIdleMode(_ generation: Machine.Generation) async {
    do {
      try await idle.windowOpened(source: source, generation: generation)
    } catch {
      Self.log.notice("idle mode \(self.idle.kind.rawValue, privacy: .public) unavailable here; the mic stays held")
    }
  }

  /// After an interruption: the session back up, then — in front — the source
  /// started again, or — from the background, where iOS refuses a start — a
  /// wait for it to come back on its own. From the background that is only a
  /// resume when the idle mode is live too: a source parked under a keeper
  /// that died can't be started from there, so the window waits for the next
  /// foreground (`needsForeground`) rather than report a mic that isn't. The
  /// idle mode takes over again after a start, so a parked mic parks again.
  private func tryResume(_ generation: Machine.Generation, mayStart: Bool) async {
    awaitingSource = nil
    lastError = nil
    do {
      try await audioSession.activate()
    } catch {
      lastError = ListeningSourceFailure.configureFailed(code: (error as NSError).code).errorDescription
      feed(.resumeFailed(generation, .micBusy))
      return
    }
    if mayStart {
      guard appState() != .background else {
        feed(.resumeFailed(generation, .needsForeground))
        return
      }
      do {
        try await source.hold()
      } catch {
        lastError = CaptureFailure.sentence(for: error)
        Self.log.error("resume start failed: \(error.localizedDescription, privacy: .public)")
        feed(.resumeFailed(generation, CaptureFailure.reason(for: error)))
        return
      }
    }
    let polls = Int(Self.resumePoll / Self.resumePollStep)
    // Only the source is waited for: a keeper can't restart from the
    // background, so once the source is back the idle mode's answer is final.
    for _ in 0..<polls where !source.isOpen {
      try? await clock.sleep(for: Self.resumePollStep)
    }
    guard source.isOpen else {
      Self.log.notice("resume: the source did not come back within \(Self.resumePoll, privacy: .public)")
      if !mayStart, !sessionInterrupted { awaitingSource = generation }
      feed(.resumeFailed(generation, .interrupted))
      return
    }
    guard mayStart || idle.isLive else {
      Self.log.notice("resume: the source is parked without a live idle mode; waiting for foreground")
      feed(.resumeFailed(generation, .needsForeground))
      return
    }
    if mayStart, state?.idle != .held {
      feed(.idleChanged(generation, .held))
    }
    feed(.resumed(generation))
    if mayStart { await takeIdleMode(generation) }
  }

  /// The idle mode lets go first — and is waited for, so a window opened
  /// right after (a hop over an interrupted one) never parks under a keeper
  /// still on its way out — then the source closes.
  private func closeSource(_ generation: Machine.Generation) async {
    awaitingSource = nil
    await idle.windowClosing()
    await source.close()
    feed(.closed(generation))
  }

  // MARK: The timers

  /// Replaces the expiry timer; a date already past fires at once.
  private func scheduleExpiry(_ date: Date, _ generation: Machine.Generation) {
    expiry?.cancel()
    let delay = date.timeIntervalSince(now())
    guard delay > 0 else {
      expiry = nil
      feed(.expired(generation))
      return
    }
    let clock = clock
    expiry = Task { [weak self] in
      try? await clock.sleep(for: .seconds(delay))
      guard !Task.isCancelled else {
        return
      }
      self?.feed(.expired(generation))
    }
  }

  private func cancelExpiry() {
    expiry?.cancel()
    expiry = nil
  }

  /// Renews the record every `SharedStore.appHeartbeatInterval` for as long as
  /// the process runs, in every state of the window — with `micLive` as the
  /// idle mode reads it while a window exists, false with none — so the
  /// keyboard sees a lease that lapses within seconds of the app dying and
  /// never while it lives (DESIGN.md). Started once, by `start()`.
  func startHeartbeat() {
    heartbeat?.cancel()
    let clock = clock
    heartbeat = Task { [weak self] in
      while !Task.isCancelled {
        try? await clock.sleep(for: .seconds(SharedStore.appHeartbeatInterval))
        guard !Task.isCancelled else {
          return
        }
        self?.beat()
      }
    }
  }

  func logTransition(from: Machine.State, to: Machine.State, on event: Machine.Event) {
    let generation = to.generation.map(String.init) ?? from.generation.map(String.init) ?? "none"
    Self.log.notice(
      "window \(from.window.rawValue, privacy: .public) → \(to.window.rawValue, privacy: .public) on \(event.name, privacy: .public) gen=\(generation, privacy: .public) launch=\(self.launchID, privacy: .public)"
    )
    let fields = [
      "from": from.window.rawValue, "to": to.window.rawValue, "event": event.name, "gen": generation,
      "launch": launchID.uuidString,
    ]
    DeviceTrace.record("window", fields)
  }

  // MARK: The record

  /// Writes the record for the keyboard and remembers it for the home
  /// screen. A successful open or recovery clears any remaining error.
  /// Internal for `start()`'s launch record, across the file split.
  func publish(_ record: ListeningState) {
    let changed = state?.window != record.window
    state = record
    if record.window == .opening || record.window == .open { lastError = nil }
    store.publish(record)
    let fields = [
      "window": record.window.rawValue, "idle": record.idle.rawValue, "micLive": String(record.micLive),
      "seq": String(record.sequence), "reason": record.reason?.rawValue ?? "",
    ]
    DeviceTrace.record("state", fields)
    if changed { onStateChanged?(record) }
    onRecord?(record)
  }
}
