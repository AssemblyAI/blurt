import BlurtAssemblyAI
import BlurtEngine

/// The set of engine collaborators `AppCoordinator` composes into a
/// `DictationSession` — exactly the three pipeline seams, since
/// `MicCaptureProtocol` itself carries the mic's side features (the loudness
/// `levels` stream and `warmUp()`, both defaulted for stubs). Bundling them
/// behind one value lets the app swap the whole pipeline for deterministic test
/// doubles (see `DictationComponents.uiTest()`) without `AppCoordinator` knowing
/// which implementation it got — production wiring stays the default.
struct DictationComponents {
  let mic: any MicCaptureProtocol
  let transcriber: any TranscriberProtocol
  let injector: any InjectorProtocol
  /// The press-time microphone-grant check, combined with the API-key check
  /// into the session's readiness gate: a press with the grant missing is
  /// refused as `.microphonePermissionMissing` before any capture. A seam
  /// because it reads real TCC state, which the UI tests' stub mic doesn't need.
  let microphoneBlocker: @Sendable () -> BlurtError?

  /// The real pipeline: a fresh `MicCapture`, the AssemblyAI dictation transcriber,
  /// and the clipboard-paste injector. This is what `AppCoordinator` builds, so
  /// production behavior is unchanged by the test seam existing.
  /// `dictationOrigin` is the signed-in key's dictation host
  /// (`AssemblyAIAccount.dictationOrigin`); production when it holds none.
  /// `onKeyRejected` hears about a dictation refused for its key, and which key
  /// (`KeyRejectionReporter`), so the key model can remember it and the
  /// account can renew at once.
  static func production(
    dictationOrigin: DictationOrigin? = nil,
    onKeyRejected: @escaping @Sendable (CredentialFingerprint?) -> Void = { _ in
      // No listener by default: a caller with no account has nothing to renew.
    }
  ) -> Self {
    Self(
      mic: MicCapture(),
      transcriber: KeyRejectionReporter(
        // A trailing closure would bind to the earlier `apiKeyProvider`
        // parameter, not `baseURL`, so the label has to stay.
        // swiftlint:disable:next trailing_closure
        AssemblyAITranscriber(baseURL: {
          dictationOrigin?.current ?? AssemblyAITranscriber.defaultBaseURL
        }),
        onRejected: onKeyRejected
      ),
      injector: KeyInjector()
    ) { PermissionsChecker.microphoneBlocker() }
  }
}

// The key-storage seam (`APIKeyGateway`, with `ProductionAPIKeyStore` and the
// UI tests' `InMemoryAPIKeyStore`) lives in the engine —
// `Sources/BlurtEngine/Config/APIKeyGateway.swift` — so hosts and tests share
// one set of conformances.
//
// The UI-test sentinel API keys live in the shared `UITestIdentifiers`
// (Shared/UITestIdentifiers.swift), alongside the other test-facing constants.
