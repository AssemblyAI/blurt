#if os(macOS)
  import Foundation
  import os

  /// Reads text aloud with the provider's streaming TTS (`SpeechSynthesizing`).
  /// This is the engine half of
  /// the read-aloud and ask keys (`SelectionSpeechRouting`); the app decides when
  /// to call it.
  ///
  /// `speak` runs until the last sample has played. To stop early, cancel the task
  /// that is awaiting it: cancellation silences playback at once and cancels the
  /// request in flight.
  struct SelectionSpeaker: ReadAloudSpeaker {
    /// The most text one press will read: a long article (about 15,000 words).
    /// Reading is paced by listening (`bufferTarget`), so a long selection costs
    /// only as much TTS as is heard before it's stopped.
    static let maxCharacters = 100_000

    /// How far ahead of the listener the reading runs, in seconds: the next
    /// piece is asked for once less than this is queued. Comfortably longer
    /// than a piece's rewrite and first audio, so pieces join without a gap.
    static let bufferTarget: Double = 30

    /// How long queued audio may stop draining before the read fails
    /// (`ReadAloudPlaybackError.stalled`) instead of waiting forever, as it did
    /// when no output device advanced the clock. Far longer than output
    /// pauses on its own for: an AirPods handoff or a route change holds the
    /// clock for a few seconds and then plays on with the queue intact.
    static let bufferStallTimeout: Duration = .seconds(30)

    private static let logger = HostIdentity.current.logger("SelectionSpeech")

    private let synthesizer: any SpeechSynthesizing
    private let llm: ReadAloudLLM
    private let clock: any Clock<Duration>
    private let makeSink: @Sendable (_ rate: Double) -> any PCMSink
    /// Where each read's audio is kept and who hears about it; nil keeps none.
    private let clips: ReadClipSink?

    /// The speaker `services` provide: their voice, and their LLM for the
    /// listening rewrite and the spoken answers.
    init(services: SpeechServices, clips: ReadClipSink? = nil) {
      let voice = services.synthesizer
      self.init(synthesizer: voice, llm: ReadAloudLLM(gateway: services.gateway), clips: clips) { rate in
        StreamingPCMPlayer(sampleRate: voice.sampleRate, rate: rate)
      }
    }

    /// `makeSink` is the playback seam, handed the style's rate. There is one
    /// sink per `speak`, so a cancelled read can't bleed into the next one.
    /// `clock` times the stall check; it stops while the Mac sleeps, as the
    /// audio clock does, so a read doesn't wake up already "stalled".
    init(
      synthesizer: any SpeechSynthesizing,
      llm: ReadAloudLLM,
      clips: ReadClipSink? = nil,
      clock: any Clock<Duration> = SuspendingClock(),
      makeSink: @escaping @Sendable (_ rate: Double) -> any PCMSink
    ) {
      self.synthesizer = synthesizer
      self.llm = llm
      self.clips = clips
      self.clock = clock
      self.makeSink = makeSink
    }

    /// The selected text in the frontmost app, or nil when there is none, when
    /// the field is secure, or when it can't be read.
    ///
    /// Accessibility first. The read is synchronous cross-process IPC that can
    /// block a thread for the AX timeout against a hung app, so it runs off the
    /// cooperative pool (`BlockingIPC.run`). When AX can't reach a
    /// focused element, or the one it reaches won't say what is selected, it
    /// falls back to copying the selection (`SelectionCopy`).
    static func focusedSelection() async -> String? {
      let read = await BlockingIPC.run { FocusCapture.captureSelectedText(maxChars: maxCharacters) }
      return await resolve(read, copy: SelectionCopy())
    }

    /// Split from `focusedSelection` so the fallback rule is testable without AX.
    static func resolve(_ read: FocusCapture.SelectionRead, copy: SelectionCopy) async -> String? {
      switch read {
      case .text(let text):
        text

      case .noSelection:
        nil

      case .unreadable:
        await copy.copySelection(maxCharacters: maxCharacters)
      }
    }

    /// Reads `text` in `style`, a piece at a time (`ListeningChunks`): each
    /// rewritten for listening first when it skips jargon, then spoken in its
    /// voice and played at its rate, the next asked for only as the listening
    /// catches up (`bufferTarget`). `onLevel`, when
    /// given, hears the loudness of what's playing about 20 times a second
    /// while it plays, then a final 0 — the pill's meter.
    /// The selection arrives with the whitespace around it, which Rewrite
    /// Selection keeps (`SelectionEdges`); a read wants only the words, and so
    /// does the kept clip's text.
    func speak(
      _ text: String, style: ReadAloudStyle = .standard, onLevel: (@Sendable (Float) -> Void)? = nil
    ) async throws {
      let words = text.trimmingCharacters(in: .whitespacesAndNewlines)
      try await speak(words, style: style, onLevel: onLevel, request: nil, keepClip: true)
    }

    /// Plays a voice sample from Settings without writing a clip or saving a
    /// Library entry.
    func preview(_ text: String, style: ReadAloudStyle) async throws {
      let words = text.trimmingCharacters(in: .whitespacesAndNewlines)
      try await speak(words, style: style, onLevel: nil, request: nil, keepClip: false)
    }

    /// `speak`, kept as a clip (`clips`) when `keepClip` is true and there is
    /// somewhere to keep it: the audio is copied as it is queued and trimmed to
    /// what played when the read is stopped (`ClipRecordingSink`), and the clip
    /// is reported however the read ends — finished, stopped or failed part-way
    /// — as long as some of it was heard. `request` is the question an answer replied to.
    private func speak(
      _ text: String,
      style: ReadAloudStyle,
      onLevel: (@Sendable (Float) -> Void)?,
      request: String?,
      keepClip: Bool = true
    ) async throws {
      let pieces = ListeningChunks.chunks(of: text)
      guard !pieces.isEmpty else {
        return
      }
      let writer = keepClip ? makeClipWriter() : nil
      let base = makeSink(style.rate)
      let player: any PCMSink = writer.map { ClipRecordingSink(base: base, writer: $0) } ?? base
      defer { finishClip(writer, text: text, request: request) }
      // At the mic meter's rate, and only on a change: the silence before the
      // first audio and between words is a run of zeros the pill needn't hear.
      let meter = onLevel.map { onLevel in
        Task {
          var last: Float?
          while !Task.isCancelled {
            let level = player.currentLevel
            if level != last { onLevel(level) }
            last = level
            try? await Task.sleep(for: .seconds(MicCapture.meterIntervalSeconds))
          }
        }
      }
      defer {
        meter?.cancel()
        onLevel?(0)
      }
      try await withTaskCancellationHandler {
        do {
          for piece in pieces {
            // A stall fails the read, so the rest isn't dropped as if it had
            // been heard: the catch below stops playback and the caller says so.
            guard try await waitForRoom(in: player) else {
              throw ReadAloudPlaybackError.stalled
            }
            let spoken = style.skipsJargon ? try await forListening(piece) : piece
            // A stop that landed while the rewrite's answer was already on its
            // way back: nothing more should play, and no request should go out.
            try Task.checkCancellation()
            for try await chunk in synthesizer.speech(for: spoken, voiceID: style.voiceID) {
              player.enqueue(chunk)
            }
            // A stopped read's stream just ends — iteration doesn't throw on
            // cancellation — so say it was stopped rather than drain as if done.
            try Task.checkCancellation()
          }
        } catch {
          player.stop()
          throw error
        }
        await player.drain()
      } onCancel: {
        player.stop()
      }
    }

    /// Answers a spoken `request` about `selection` and reads the answer aloud in
    /// `style`'s voice and rate. The answer is already written to be heard, so it skips the
    /// listening rewrite. No fallback: when the answer fails, there is nothing
    /// else to read.
    func answer(
      _ request: String,
      about selection: String,
      style: ReadAloudStyle,
      onLevel: (@Sendable (Float) -> Void)? = nil
    ) async throws {
      let reply = try await llm.answer(request, about: selection.trimmingCharacters(in: .whitespacesAndNewlines))
      try Task.checkCancellation()
      try await speak(reply, style: style.verbatim, onLevel: onLevel, request: request)
    }

    /// The provider's voice for `id`, its default for nil or an unknown id.
    func voice(for id: String?) -> ReadAloudVoice? {
      synthesizer.voices.first { $0.id == id } ?? synthesizer.voices.first
    }

    /// A writer for this read's clip, when clips are kept and the file opens.
    private func makeClipWriter() -> WAVWriter? {
      clips.flatMap { clips in
        do {
          return try WAVWriter(
            url: clips.directory.appending(path: TranscriptStore.readAloudClipFileName(at: .now)),
            sampleRate: synthesizer.sampleRate
          )
        } catch {
          HostIdentity.current.logger("ReadAloud").error("Could not create a read-aloud clip.")
          return nil
        }
      }
    }

    /// Closes the clip and reports it, or drops the file if nothing was heard.
    private func finishClip(_ writer: WAVWriter?, text: String, request: String?) {
      guard let writer, let clips else {
        return
      }
      if writer.finish() > 0 {
        clips.onClip(ReadClip(text: text, audioURL: writer.url, request: request))
      } else {
        do {
          try FileManager.default.removeItem(at: writer.url)
        } catch {
          HostIdentity.current.logger("ReadAloud").error("Could not remove empty read-aloud clip.")
        }
      }
    }

    /// Returns true once less than `bufferTarget` seconds of audio are queued, so
    /// the next piece is synthesized only as listening reaches it, or false once
    /// `bufferedSeconds` stops draining for `bufferStallTimeout`.
    private func waitForRoom(in player: any PCMSink) async throws -> Bool {
      let opened = clock
      return try await waitForRoom(in: player, on: opened)
    }

    /// Generic over the clock so its instants compare; `clock`, an existential,
    /// is opened at the call.
    private func waitForRoom(
      in player: any PCMSink,
      on activeClock: some Clock<Duration>
    ) async throws -> Bool {
      // Sleep out the excess — it drains at listening speed — then look again:
      // between a quarter second (should the clock stall) and a second, so a
      // wait of minutes is a wake a second rather than four.
      var lowestBuffered = Double.infinity
      var stallDeadline = activeClock.now.advanced(by: Self.bufferStallTimeout)
      while true {
        // Read once: the player's queue follows the live media clock.
        let remaining = player.bufferedSeconds - Self.bufferTarget
        guard remaining > 0 else {
          return true
        }
        if remaining < lowestBuffered {
          lowestBuffered = remaining
          stallDeadline = activeClock.now.advanced(by: Self.bufferStallTimeout)
        } else if activeClock.now >= stallDeadline {
          return false
        }
        try await activeClock.sleep(for: .seconds(min(1, max(0.25, remaining))))
      }
    }

    /// `text` rewritten by `ReadAloudLLM`, or `text` itself when the rewrite
    /// fails: hearing the jargon beats hearing nothing. A stop during the rewrite
    /// is the one failure that doesn't fall back, since nothing should play.
    private func forListening(_ text: String) async throws -> String {
      do {
        return try await llm.rewriteForListening(text)
      } catch {
        try Task.checkCancellation()
        Self.logger.error(
          "read-aloud rewrite failed (\(VoiceCommandRun.logName(of: error), privacy: .public)), reading verbatim: \(error.localizedDescription, privacy: .private)"
        )
        return text
      }
    }
  }
#endif
