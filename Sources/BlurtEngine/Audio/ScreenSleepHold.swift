#if os(macOS)
  import Foundation

  /// Prevents macOS idle display sleep and automatic screen locking while a
  /// recording or dictation capture is in progress.
  @preconcurrency
  @MainActor
  public final class ScreenSleepHold {
    private let reason: String
    private let beginActivity: (String) -> any NSObjectProtocol
    private let endActivity: (any NSObjectProtocol) -> Void
    private var token: (any NSObjectProtocol)?

    /// Whether an idle-display-sleep assertion is currently held.
    public var isHeld: Bool { token != nil }

    /// Creates a sleep hold backed by `ProcessInfo.beginActivity`.
    public convenience init(reason: String = "Recording audio") {
      self.init(
        reason: reason,
        beginActivity: { activityReason in
          ProcessInfo.processInfo.beginActivity(
            options: [.idleDisplaySleepDisabled, .idleSystemSleepDisabled, .userInitiated],
            reason: activityReason
          )
        },
        endActivity: { activity in
          ProcessInfo.processInfo.endActivity(activity)
        }
      )
    }

    init(
      reason: String,
      beginActivity: @escaping (String) -> any NSObjectProtocol,
      endActivity: @escaping (any NSObjectProtocol) -> Void
    ) {
      self.reason = reason
      self.beginActivity = beginActivity
      self.endActivity = endActivity
    }

    /// Acquires the display-sleep assertion when `held` is `true`, or releases it when `false`.
    public func setHeld(_ held: Bool) {
      if held {
        guard token == nil else {
          return
        }
        token = beginActivity(reason)
      } else if let current = token {
        token = nil
        endActivity(current)
      }
    }

    isolated deinit {
      if let current = token {
        endActivity(current)
      }
    }
  }
#endif
