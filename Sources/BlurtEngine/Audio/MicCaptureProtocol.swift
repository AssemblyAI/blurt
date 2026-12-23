public import Foundation

public protocol MicCaptureProtocol: Sendable {
  /// Loudness feed for a meter UI: `0…1`, emitted while recording. Declared on
  /// the protocol so hosts read the meter through the same seam they inject
  /// instead of every composition threading a side-channel stream. A capture
  /// with no meter returns an already-finished stream.
  var levels: AsyncStream<Float> { get }

  /// Begin capturing 16 kHz mono 16-bit PCM. Throws on permission/device failure.
  ///
  /// **May hold until the input device actually delivers frames.** A Bluetooth
  /// route spends up to ~2.5 s switching into its mic-capable profile before any
  /// audio flows, and the OS captures nothing in that window. Hosts render the
  /// whole in-flight call as a distinct "connecting" state (the pipeline's
  /// `.connecting` phase), with the "speak now" cues — the recording pill, the
  /// start chime — arriving only on return. A conformer that returns before
  /// frames flow cues the user to speak into a dead mic, and the first words of
  /// the utterance are unrecoverable.
  ///
  /// Returns the live PCM feed for the capture it just started: raw S16LE
  /// chunks in arrival order, ending when the capture stops. This is what makes
  /// the upload chunked — the dictation request opens at press and drains this
  /// while the user speaks, so ending the feed is what tells the service the
  /// utterance is over.
  ///
  /// Handed back by `start()` rather than fetched separately so the ordering
  /// cannot be got wrong: a feed always belongs to a capture that is running,
  /// and there is no window in which to ask for one before (or after) there is
  /// anything behind it. Asking separately raced the release — the capture could
  /// already have been torn down, and the answer was an empty feed that uploaded
  /// an utterance with no audio in it.
  func start() async throws -> AsyncStream<Data>
  /// Stop capture and return how many bytes of audio it produced.
  ///
  /// A count, not the audio: the recording is uploaded on the feed `start()`
  /// returned, as it is captured, so by the time capture stops there is nothing
  /// left to hand anyone. All the release path still needs is whether there was
  /// enough of it to be worth transcribing (`RecordingLimits.minPCMBytes`).
  /// Returning the blob as well meant copying every byte a second time and
  /// holding a duplicate of the whole utterance until release.
  ///
  /// `throws` so a conformer whose teardown can genuinely fail surfaces it
  /// instead of silently reporting a clean stop; `MicCapture` never does.
  func stop() async throws -> Int
  /// Stop capture and discard the audio — the teardown behind a *cancel*, where
  /// the user asked for nothing to happen. Split from `stop()` because the two
  /// want opposite things: `stop()` may legitimately spend time preserving the
  /// captured audio (`MicCapture` waits out a Bluetooth link's tail before
  /// ending the recording), whereas a cancel must take effect immediately and
  /// has nothing to preserve. A capture with no cancel-specific teardown
  /// stops and discards what `stop()` returns.
  func cancelCapture() async throws
  /// Optionally pay whatever set-up cost the first `start()` would otherwise
  /// pay on the hot path. Must **not** open the input device — no capture, no
  /// mic indicator, nothing held between presses — and must not throw; a failure
  /// just means `start()` pays it. `MicCapture` documents what is and isn't
  /// pre-payable here, which is less than it looks. A capture with nothing to
  /// pre-pay does nothing.
  func warmUp() async
  /// Sets what to tell when a capture this conformer started ends on its own —
  /// the device disconnected or stopped delivering after `start()` returned —
  /// rather than through `stop()` or `cancelCapture()`. Set before `start()`,
  /// so no part of a live capture goes unwatched; called at most once per
  /// capture, and only while that capture is still the active one.
  ///
  /// The handler decides how the capture ends: `DictationSession` releases it,
  /// so the words captured before the drop are still sent, and ends with a
  /// notice naming the device. A conformer that leaves the capture running
  /// behind a silent device instead cues the user to keep talking into it.
  /// The default does nothing, for a capture that can't tell.
  func onInterruption(_ handler: @escaping @Sendable (CaptureInterruption) async -> Void) async
}

extension MicCaptureProtocol {
  // swiftlint:disable async_without_await unneeded_escaping - default witness must match protocol signature.
  /// Never calls `handler`: a capture with no way to notice its input
  /// vanishing (a test double, or a host's own source) reports nothing.
  ///
  /// Spelled exactly as the requirement, `@escaping` and `async` included,
  /// though it needs neither: a witness without them is a different overload,
  /// and a call through `any MicCaptureProtocol` then resolves to it instead
  /// of the requirement — `MicCapture`'s own would never be called.
  @preconcurrency
  public func onInterruption(_: @escaping @Sendable (CaptureInterruption) async -> Void) async {
    // Nothing to watch.
  }
  // swiftlint:enable async_without_await unneeded_escaping
}
