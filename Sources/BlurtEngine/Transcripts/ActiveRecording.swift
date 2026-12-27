#if os(macOS)
  import Foundation

  /// One live recording in flight for `TranscriptsModel`: owns the audio file
  /// URL, realtime session, feed tasks, quiet-stop tracker, and bounded
  /// teardown/cancellation ordering (#905, #906).
  @MainActor
  struct ActiveRecording {
    /// Upper bound on waiting for a live session to drain after Stop before
    /// saving the local `.m4a` and restoring the UI.
    static let finishingTimeout: Duration = .seconds(15)

    let url: URL
    let realtime: any LiveTranscribing
    let audio: AsyncStream<Data>.Continuation
    let start: Task<Void, Never>
    let pump: Task<Void, Never>
    let turns: Task<Void, Never>
    var quietStop: RecordingQuietStop

    /// Opens the output directory, starts the recorder and audio pump, and
    /// begins the live realtime session — or tears everything down on failure.
    static func start(
      at url: URL,
      recorder: any RecordingCapture,
      realtime: any LiveTranscribing,
      turns: () -> Task<Void, Never>
    ) throws -> Self {
      let (stream, feed) = AsyncStream.makeStream(of: Data.self)
      let pumpTask = Task {
        for await slice in stream { await realtime.send(slice) }
      }
      do {
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try recorder.start(to: url) { feed.yield($0) }
      } catch {
        feed.finish()
        pumpTask.cancel()
        Task { await realtime.cancel() }
        throw error
      }
      return Self(
        url: url,
        realtime: realtime,
        audio: feed,
        start: Task { await realtime.start() },
        pump: pumpTask,
        turns: turns(),
        quietStop: RecordingQuietStop(now: .now)
      )
    }

    /// Waits for the live session to start, drain and finish within `timeout`;
    /// on expiry cancels it so the `.m4a` still saves and the UI never wedges.
    /// False when it expired, so the last words may be missing.
    func awaitFinish(on clock: some Clock<Duration>, timeout: Duration) async -> Bool {
      let (stream, signal) = AsyncStream.makeStream(of: Bool.self)
      let drain = Task {
        await start.value
        await pump.value
        await realtime.finish()
        await turns.value
        signal.yield(true)
      }
      let timer = Task {
        do {
          try await clock.sleep(for: timeout)
        } catch {
          return
        }
        signal.yield(false)
      }
      let completed = await withTaskCancellationHandler {
        var iterator = stream.makeAsyncIterator()
        return await iterator.next() ?? false
      } onCancel: {
        signal.finish()
      }
      timer.cancel()
      drain.cancel()
      if !completed {
        cancelRealtime()
      }
      return completed
    }

    /// Lets go of a live session that failed while the recorder carries on
    /// writing the file: audio it hands over from here goes nowhere.
    func abandonLive() {
      audio.finish()
      cancelRealtime()
    }

    /// Stops capturing and ends the audio feed — every way a recording ends.
    func endCapture(on recorder: any RecordingCapture, dropUnsent: Bool) {
      recorder.stop()
      audio.finish()
      if dropUnsent { pump.cancel() }
    }

    /// Cancels the live session after its `start` task settles so `cancel()`
    /// can never run before `start()` and leave a zombie socket.
    func cancelRealtime() {
      start.cancel()
      pump.cancel()
      turns.cancel()
      Task {
        await start.value
        await realtime.cancel()
      }
    }

    /// Tears down capture and cancels the live session in one step.
    func abort(on recorder: any RecordingCapture) {
      endCapture(on: recorder, dropUnsent: true)
      cancelRealtime()
    }
  }
#endif
