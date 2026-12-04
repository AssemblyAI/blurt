// The public, defaulted initializer, split from `DictationSession.swift` for the
// lint file-length budget. Only a delegating initializer can live in an
// extension: the designated one, which sets the stored properties, stays with
// them.
extension DictationSession {
  /// The production entry point: the real log, and the real focus capture unless the host
  /// supplies its own (`hostFocusCapture`: the iOS app, whose keyboard knows the text before
  /// the cursor). Delegates to the seam-carrying initializer in `DictationSession.swift`, which
  /// can't be public.
  @preconcurrency
  public init(
    mic: any MicCaptureProtocol,
    transcriber: any TranscriberProtocol,
    injector: any InjectorProtocol,
    maxRecordingSeconds: Double = RecordingLimits.autoReleaseSeconds,
    clock: any Clock<Duration> = ContinuousClock(),
    keyTermsProvider: (@Sendable () -> [String])? = nil,
    pressStyleProvider: (@Sendable (PressStyle.Source) -> PressStyle)? = nil,
    textShortcutsProvider: (@Sendable () -> [TextShortcut])? = nil,
    readinessCheck: @escaping @Sendable () -> BlurtError? = { nil },
    onTranscriptDelivered: (@Sendable (String, RecentDictations) -> Void)? = nil,
    hostFocusCapture: HostFocusCapture? = nil
  ) {
    self.init(
      mic: mic,
      transcriber: transcriber,
      injector: injector,
      maxRecordingSeconds: maxRecordingSeconds,
      clock: clock,
      keyTermsProvider: keyTermsProvider,
      pressStyleProvider: pressStyleProvider,
      textShortcutsProvider: textShortcutsProvider,
      readinessCheck: readinessCheck,
      onTranscriptDelivered: onTranscriptDelivered,
      seams: hostFocusCapture.map(Seams.init(hostFocusCapture:)) ?? .production
    )
  }
}
