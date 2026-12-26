/// The validate-then-save flow behind the setup/settings screen's Save/Update
/// button. Owned in the engine — rather than in the app coordinator — so its
/// central invariant is unit-tested: **an unverified key never persists.** A key
/// is written only after the provider actively accepts it (`.valid`); a rejected
/// key (`.invalid`) or an unreachable server (`.unreachable`) leaves the stored
/// key untouched, and a write that doesn't survive a read-back is surfaced as
/// `.saveFailed` instead of silently claiming success.
public struct APIKeySubmission: Sendable {
  /// Outcome of a submission attempt. `.invalid`/`.unreachable` mirror
  /// `KeyValidation` (nothing was saved); `.saveFailed` means the key
  /// validated but couldn't be written to (or read back from) storage.
  public enum Outcome: Sendable, Equatable {
    case valid
    case invalid
    case unreachable
    case saveFailed
  }

  /// How a failed submission should be reported. The *classification* is the
  /// case: a problem the user can fix by editing the field belongs inline, while
  /// a system fault retyping can't touch belongs in an alert — the convention
  /// that makes the inline cases legible as "retype this" rather than "something
  /// broke". Owned here, next to the outcomes it classifies, for the same reason
  /// as `PipelinePhase.setupBlocker`: the shell renders the engine's single
  /// judgement instead of re-deriving it, so adding an `Outcome` case can't
  /// silently ship with the wrong severity.
  public enum FailureReport: Sendable, Equatable {
    /// Recoverable — show `message` beside the field and let the user retry.
    case inline(message: String)
    /// A genuine fault (the Keychain write itself failed). Retyping the key
    /// can't fix it, so present it as an alert.
    case alert(title: String, message: String)
  }

  /// AssemblyAI didn't answer — a pasted key's check, or a sign-in's exchange.
  package static let unreachableMessage = "Couldn’t reach AssemblyAI. Check your internet connection and try again."
  /// The Keychain as the error messages name it: the Mac's, or the phone's.
  package static let keychainName: String = {
    #if os(macOS)
      "the keychain on this Mac"
    #else
      "the keychain on this device"
    #endif
  }()

  private let keyStore: any APIKeyGateway
  private let validate: @Sendable (String) async -> KeyValidation

  /// The validation outcome is injected as a closure: production passes
  /// the provider's real key check (`BlurtAssemblyAI`'s `APIKeyValidator.blurt()`),
  /// UI testing passes an offline stub (so the settings flow runs without a
  /// network), and tests inject outcomes directly to cover the mapping and the
  /// never-save-unverified invariant — all through the one real submit path.
  @preconcurrency
  public init(
    keyStore: any APIKeyGateway,
    validate: @escaping @Sendable (String) async -> KeyValidation
  ) {
    self.keyStore = keyStore
    self.validate = validate
  }

  /// Writes `key` to the store. Returns true only when a non-empty key is
  /// actually readable back after the write — an empty or whitespace-only key
  /// is rejected before touching storage so it cannot delete an existing key
  /// (deletion is reserved for `clear()` / `save(nil)`).
  @discardableResult
  public func save(_ key: String) -> Bool {
    guard let trimmed = key.trimmedNonEmpty() else {
      return false
    }
    return keyStore.save(trimmed) && keyStore.hasKey
  }

  /// Verifies `key` against AssemblyAI and saves it only when AssemblyAI
  /// actively accepts it. On `.invalid`/`.unreachable` the caller surfaces an
  /// inline error and the user retries — the stored key is left untouched.
  public func submit(_ key: String) async -> Outcome {
    guard let trimmed = key.trimmedNonEmpty() else {
      return .invalid
    }
    switch await validate(trimmed) {
    case .valid:
      return save(trimmed) ? .valid : .saveFailed

    case .invalid:
      return .invalid

    case .unreachable:
      return .unreachable
    }
  }
}

extension APIKeySubmission.Outcome {
  /// How to report this outcome, or `nil` for `.valid` — which has nothing to
  /// report: the key verified and stored, so the sheet just closes.
  public var failureReport: APIKeySubmission.FailureReport? {
    switch self {
    case .valid:
      nil

    case .invalid:
      .inline(message: "AssemblyAI didn’t accept this API key. Check the key and try again.")

    case .unreachable:
      .inline(message: APIKeySubmission.unreachableMessage)

    case .saveFailed:
      .alert(
        title: "Blurt couldn’t save your API key.",
        message:
          "Check that Blurt can access \(APIKeySubmission.keychainName), then try again."
      )
    }
  }
}

extension APIKeySubmission.FailureReport {
  // periphery:ignore - public for the iOS app (App/BlurtiOS), which the Mac scan doesn't index.
  /// The report as one line beside the field, for a host that shows even the
  /// alert case inline (the iPhone app's key entry): an alert's title, then
  /// its message.
  public var inlineText: String {
    switch self {
    case .inline(let message):
      message

    case let .alert(title, message):
      "\(title) \(message)"
    }
  }
}
