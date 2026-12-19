#if targetEnvironment(simulator)
  import AudioToolbox
  import BlurtEngine
  import Foundation
  import Synchronization

  /// The simulator's microphone. `AVCaptureSession` carries no audio there
  /// (FigCaptureSessionSimulator fails with -12782 the moment it starts), so
  /// this feeds the same stream from an Audio Queue that asks for the dictation
  /// format outright — 16 kHz mono 16-bit — and lets Core Audio convert from
  /// the Mac's microphone. Never built for a phone; `WindowedAudioSource` is
  /// the real thing and this only has to be good enough to exercise the loop.
  ///
  /// Debug builds also fail on request (`BLURT_SIM_FAULT`, `Fault`,
  /// `SimulatorAudioSource+Fault.swift`): the failures and events a phone's
  /// microphone produces, so the app's and the keyboard's answers to each can
  /// be seen without a phone call.
  nonisolated final class SimulatorAudioSource: ListeningSource, @unchecked Sendable {
    /// 100 ms per buffer, three in flight.
    private static let bufferBytes: UInt32 = 3_200
    private static let bufferCount = 3
    /// One frame of the engine's capture geometry: a sample per channel.
    private static let bytesPerFrame = RecordingLimits.bytesPerSample * RecordingLimits.channelCount
    private static let log = HostIdentity.current.logger("Capture")

    #if DEBUG
      /// `BLURT_SIM_AUDIO_FILE`: a 16 kHz mono 16-bit WAV played into every
      /// utterance in place of the Mac's microphone, at the queue's own pace,
      /// so a probe can dictate real speech with nobody speaking; debug builds
      /// only.
      private static let scripted: Data? = ProcessInfo.processInfo.environment["BLURT_SIM_AUDIO_FILE"]
        .flatMap { try? Data(contentsOf: URL(filePath: $0)) }
        .flatMap(pcmBody)
    #endif

    /// Core Audio's callback: a C function pointer, so it captures nothing and
    /// finds its way back to the source through the user-data pointer.
    private static let deliver: AudioQueueInputCallback = { userData, queue, buffer, _, _, _ in
      guard let userData else {
        return
      }
      let source = Unmanaged<SimulatorAudioSource>.fromOpaque(userData).takeUnretainedValue()
      let count = Int(buffer.pointee.mAudioDataByteSize)
      if count > 0 { source.ingest(Data(bytes: buffer.pointee.mAudioData, count: count)) }
      _ = AudioQueueEnqueueBuffer(queue, buffer, 0, nil)
    }

    private let feed: UtteranceFeed
    /// Core Audio can block indefinitely. Confine the handle and all lifecycle
    /// calls to this queue, never a Swift executor or a lock the feed needs.
    private let control = DispatchQueue(label: "com.assemblyai.blurt.sim.capture")
    private var queue: AudioQueueRef?
    private let opened = Atomic<Bool>(false)
    private let parking = Atomic<Bool>(false)
    private let eventSink: AsyncStream<SourceEvent>.Continuation
    let events: AsyncStream<SourceEvent>

    #if DEBUG
      private let scriptedOffset = Mutex(0)
      private let silence = SilentFrames()

      private let fault: Fault?
      /// The timed fault, counting from `open` to `close`.
      private let faultTimer = Mutex<Task<Void, Never>?>(nil)
      /// Taken away (`interruptAfter`): no frames, no starts, not open.
      private let interrupted = Atomic<Bool>(false)
      /// Dead (`runtimeErrorAfter`): the queue is gone until the window closes.
      private let dead = Atomic<Bool>(false)
      /// Whether an Audio Queue runs on the Mac's microphone. Tests say no:
      /// a runner has no microphone to assume, and feed `deliverForTesting`.
      private let usesMicrophone: Bool
      /// What the timed fault sleeps on. Tests pass a `TestClock` and step it,
      /// so a stalled runner can't push a 50 ms fault past their wait.
      private let clock: any Clock<Duration>
    #endif

    var levels: AsyncStream<Float> { feed.levels }

    var isOpen: Bool {
      #if DEBUG
        guard !interrupted.load(ordering: .acquiring), !dead.load(ordering: .acquiring) else {
          return false
        }
      #endif
      return opened.load(ordering: .acquiring)
    }

    #if DEBUG
      init(
        fault: Fault? = Fault.fromEnvironment,
        usesMicrophone: Bool = true,
        clock: any Clock<Duration> = ContinuousClock()
      ) {
        self.fault = fault
        self.usesMicrophone = usesMicrophone
        self.clock = clock
        let (stream, sink) = AsyncStream<SourceEvent>.makeStream()
        self.events = stream
        eventSink = sink
        feed = UtteranceFeed { sink.yield(.silent) }
      }
    #else
      init() {
        let (stream, sink) = AsyncStream<SourceEvent>.makeStream()
        self.events = stream
        eventSink = sink
        feed = UtteranceFeed { sink.yield(.silent) }
      }
    #endif

    deinit {
      stopOnControlQueue()
      #if DEBUG
        faultTimer.withLock { $0?.cancel() }
      #endif
    }
  }

  nonisolated extension SimulatorAudioSource {
    @concurrent
    func open() async throws {
      parking.store(false, ordering: .releasing)
      try await startQueue(parked: false)
      try Task.checkCancellation()
      opened.store(true, ordering: .releasing)
      #if DEBUG
        scheduleFault()
      #endif
    }

    @concurrent
    func park() async {
      parking.store(true, ordering: .releasing)
      await stopQueue(whenIdle: true)
    }

    @concurrent
    func hold() async throws {
      parking.store(false, ordering: .releasing)
      if isOpen { try await startQueue(parked: false) }
    }

    @concurrent
    func close() async {
      opened.store(false, ordering: .releasing)
      parking.store(false, ordering: .releasing)
      #if DEBUG
        faultTimer.withLock { $0?.cancel() }
        interrupted.store(false, ordering: .releasing)
        dead.store(false, ordering: .releasing)
      #endif
      await stopQueue()
      _ = endUtterance()
    }

    private func startQueue(parked: Bool) async throws {
      #if DEBUG
        try refuse(parked: parked)
        guard usesMicrophone, fault != .silentFrames else {
          return
        }
      #endif
      try await withCheckedThrowingContinuation { continuation in
        control.async { continuation.resume(with: Result { try self.startOnControlQueue() }) }
      }
    }

    private func startOnControlQueue() throws {
      guard queue == nil else {
        return
      }
      var format = AudioStreamBasicDescription(
        mSampleRate: Double(RecordingLimits.sampleRate),
        mFormatID: kAudioFormatLinearPCM,
        mFormatFlags: kLinearPCMFormatFlagIsSignedInteger | kLinearPCMFormatFlagIsPacked,
        mBytesPerPacket: UInt32(Self.bytesPerFrame),
        mFramesPerPacket: 1,
        mBytesPerFrame: UInt32(Self.bytesPerFrame),
        mChannelsPerFrame: UInt32(RecordingLimits.channelCount),
        mBitsPerChannel: UInt32(RecordingLimits.bitDepth),
        mReserved: 0
      )
      var created: AudioQueueRef?
      let unmanagedSelf = Unmanaged.passUnretained(self).toOpaque()
      guard AudioQueueNewInput(&format, Self.deliver, unmanagedSelf, nil, nil, 0, &created) == noErr,
        let created
      else { throw ListeningSourceFailure.noInputDevice }
      for _ in 0..<Self.bufferCount {
        var buffer: AudioQueueBufferRef?
        guard AudioQueueAllocateBuffer(created, Self.bufferBytes, &buffer) == noErr, let buffer,
          AudioQueueEnqueueBuffer(created, buffer, 0, nil) == noErr
        else {
          _ = AudioQueueDispose(created, true)
          throw ListeningSourceFailure.noInputDevice
        }
      }
      guard AudioQueueStart(created, nil) == noErr else {
        _ = AudioQueueDispose(created, true)
        throw ListeningSourceFailure.noInputDevice
      }
      queue = created
    }

    private func stopQueue(whenIdle: Bool = false) async {
      await withCheckedContinuation { continuation in
        control.async {
          if !whenIdle || !self.feed.isCapturing { self.stopOnControlQueue() }
          continuation.resume()
        }
      }
    }

    private func stopOnControlQueue() {
      guard let queue else {
        return
      }
      self.queue = nil
      _ = AudioQueueStop(queue, true)
      _ = AudioQueueDispose(queue, true)
    }

    // MARK: MicCaptureProtocol

    @concurrent
    func start() async throws -> AsyncStream<Data> {
      guard isOpen else {
        throw BlurtError.audioCaptureFailed(underlying: closedFailure())
      }
      if parking.load(ordering: .acquiring) {
        do {
          try await startQueue(parked: true)
        } catch {
          guard isOpen, !Task.isCancelled else { throw CancellationError() }
          Self.log.error("capture parked start failed: \(error.localizedDescription, privacy: .public)")
          throw BlurtError.audioCaptureFailed(underlying: error)
        }
        // Closed while the queue came up: no window, no microphone.
        guard isOpen else {
          await stopQueue()
          throw CancellationError()
        }
      }
      #if DEBUG
        scriptedOffset.withLock { $0 = 0 }
      #endif
      let stream = feed.begin()
      #if DEBUG
        if fault == .silentFrames {
          silence.start(feed: feed, clock: clock, bytes: Int(Self.bufferBytes))
        }
      #endif
      return stream
    }

    /// Why a press found no microphone: the window is closed — or, under a
    /// fault, the microphone is taken or dead.
    private func closedFailure() -> ListeningSourceFailure {
      #if DEBUG
        if interrupted.load(ordering: .acquiring) {
          return .interrupted(reason: Fault.interruptionReason)
        }
        if dead.load(ordering: .acquiring) {
          return .runtimeError(code: Fault.errorCode)
        }
      #endif
      return .windowClosed
    }

    func stop() -> Int {
      defer { releaseWhenIdle() }
      return endUtterance()
    }

    func cancelCapture() {
      _ = stop()
    }

    private func endUtterance() -> Int {
      #if DEBUG
        silence.stop()
      #endif
      return feed.end()
    }

    func warmUp() {
      // Nothing to pre-pay: the window's `open()` brings the queue up.
    }

    private func releaseWhenIdle() {
      control.async { [self] in
        if !feed.isCapturing, parking.load(ordering: .acquiring) || !isOpen { stopOnControlQueue() }
      }
    }

    /// A chunk from the Mac's microphone — or a test's — on its way to the
    /// feed: the scripted speech in its place, nothing
    /// while the microphone is taken or dead.
    private func ingest(_ chunk: Data) {
      var chunk = chunk
      #if DEBUG
        guard !interrupted.load(ordering: .acquiring), !dead.load(ordering: .acquiring) else {
          return
        }
        if let speech = Self.scripted, feed.isCapturing { chunk = nextScripted(chunk.count, from: speech) }
      #endif
      feed.deliver(chunk)
    }
  }

  #if DEBUG
    nonisolated extension SimulatorAudioSource {
      /// The samples after a WAV's `data` chunk header.
      private static func pcmBody(_ wav: Data) -> Data? {
        guard let marker = wav.range(of: Data("data".utf8)) else {
          return nil
        }
        let start = marker.upperBound + MemoryLayout<UInt32>.size
        return start < wav.count ? wav.subdata(in: start..<wav.count) : nil
      }

      /// The next `count` bytes of the scripted speech, silence once it runs out.
      private func nextScripted(_ count: Int, from speech: Data) -> Data {
        scriptedOffset.withLock { offset in
          let end = min(offset + count, speech.count)
          var chunk = offset < end ? speech.subdata(in: offset..<end) : Data()
          offset = end
          if chunk.count < count { chunk.append(Data(count: count - chunk.count)) }
          return chunk
        }
      }

      /// A test's chunk, taken the way the Audio Queue's are.
      func deliverForTesting(_ chunk: Data) { ingest(chunk) }

      /// The fault's refusal, for a start: every start, or a parked one.
      private func refuse(parked: Bool) throws {
        switch fault {
        case .refuseStart:
          throw ListeningSourceFailure.configureFailed(code: Fault.errorCode)

        case .refuseBackgroundStart where parked:
          throw ListeningSourceFailure.backgroundStartRefused(code: Fault.backgroundRefusalCode)

        default:
          return
        }
      }

      /// Starts the timed fault's clock, from the window opening.
      private func scheduleFault() {
        guard let fault, let delay = fault.delay else {
          return
        }
        let clock = clock
        let task = Task { [weak self] in
          guard (try? await clock.sleep(for: .seconds(delay))) != nil, let self else {
            return
          }
          fire(fault)
          guard case .interruptAfter = fault, (try? await clock.sleep(for: .seconds(delay))) != nil else {
            return
          }
          interrupted.store(false, ordering: .releasing)
          Self.log.notice("capture interruptionEnded (simulated)")
          eventSink.yield(.interruptionEnded)
        }
        faultTimer.withLock { timer in
          timer?.cancel()
          timer = task
        }
      }

      private func fire(_ fault: Fault) {
        switch fault {
        case .interruptAfter:
          interrupted.store(true, ordering: .releasing)
          Self.log.notice("capture interrupted reason=\(Fault.interruptionReason, privacy: .public) (simulated)")
          eventSink.yield(.interrupted(reason: Fault.interruptionReason))

        case .runtimeErrorAfter:
          dead.store(true, ordering: .releasing)
          control.async { self.stopOnControlQueue() }
          Self.log.error("capture runtimeError code=\(Fault.errorCode) (simulated)")
          eventSink.yield(.runtimeError(code: Fault.errorCode))

        case .routeChangeAfter:
          let route = "reason=\(Fault.routeChangeReason) input=\(Fault.routeInput)"
          Self.log.notice("capture route \(route, privacy: .public) (simulated)")
          feed.holdSilence()
          eventSink.yield(.routeChanged(reason: Fault.routeChangeReason, input: Fault.routeInput))

        case .refuseStart, .silentFrames, .refuseBackgroundStart:
          break
        }
      }
    }
  #endif
#endif
