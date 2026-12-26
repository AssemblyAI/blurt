/// When a recording starts and stops with a meeting — a pure state machine,
/// fed a probe of whether a meeting is on every few seconds. Its rules:
///
/// - With the "Auto-record meetings" switch on (`autoStart`), it **starts** on
///   the first probe that sees a conferencing app, and on a browser call only
///   once one has been on for `browserStartAfter` straight — voice search or a
///   site's mic test lets go long before that (#345).
/// - It **stops** only a recording bound to a meeting — one it started, or one
///   the user started while a meeting was on (the first probe after
///   `userStarted` decides) — and only once the meeting has been gone for its
///   grace straight: `appStopAfter` when a conferencing app held the mic (it
///   lets go the moment the call ends, and only then), `browserStopAfter`
///   when only a browser did (a tab can let go of the mic for a moment
///   mid-call). A meeting back within that window resets the clock, unless
///   the probe confirmed that the microphone was released between calls.
///   A recording started with no meeting on is never stopped, even if a call
///   comes and goes during it. This half works with the switch off too.
/// - If the user stops a recording while the meeting is still on, it won't
///   start another until that meeting ends: at once when a conferencing app
///   lets go, but a browser call only once it has been gone for
///   `browserStopAfter` straight (a moment's gap mid-call isn't its end), or
///   a conferencing app takes the mic — that's another meeting.
/// - A start it can't make yet (`canStart` false: the last recording is still
///   finishing) waits rather than declines: the next probe that can, starts,
///   and a browser call's clock keeps running meanwhile.
public struct MeetingAutoRecord: Sendable {
  public enum Action: Equatable, Sendable { case noChange, start, stop }

  /// What a probe saw holding the mic: a conferencing app, or only a browser.
  public enum Meeting: Equatable, Sendable { case app, browser }

  /// Keep silence in a browser call distinct from leaving the call. The
  /// browser can keep the microphone open while no one else is speaking.
  public struct Observation: Sendable {
    /// Core Audio could not report the active process list; callers should
    /// ignore this probe rather than treat it as every app releasing the mic.
    public static let failed = Self(
      meeting: nil,
      browserHasMic: false,  // mutate-ok: callers ignore Observation.failed when probeFailed is true
      probeFailed: true
    )

    let meeting: Meeting?
    let browserHasMic: Bool
    let probeFailed: Bool

    public init(mic: Set<String>, playing: Set<String>) {
      meeting = MeetingAutoRecord.meeting(in: mic, playing: playing)
      browserHasMic = mic.contains { BrowserCatalog.isBrowser($0) }
      probeFailed = false
    }

    private init(meeting: Meeting?, browserHasMic: Bool, probeFailed: Bool) {
      self.meeting = meeting
      self.browserHasMic = browserHasMic
      self.probeFailed = probeFailed
    }
  }

  /// How often the app probes.
  public static let probeInterval: Duration = .seconds(5)

  // MARK: - What counts as a meeting

  /// Conferencing apps whose microphone use means a call. One vendor's apps
  /// are matched by bundle-id prefix instead, which covers its helpers.
  static let conferencingBundleIDs: Set<String> = [
    "com.microsoft.teams2", "com.cisco.webexmeetingsapp", "com.apple.FaceTime",
    "com.hnc.Discord", "com.tinyspeck.slackmacgap", "com.tencent.tencentmeeting",
    "net.whatsapp.WhatsApp", "io.aircall.phone", "app.tuple.app",
  ]

  /// While following a meeting, sample often enough to catch a quick switch.
  /// A single missing Core Audio reading shouldn't split a call.
  var nextProbeInterval: Duration { meetingBound ? .seconds(1) : Self.probeInterval }

  public var appStopAfter: Duration
  public var browserStopAfter: Duration
  /// How long a browser call must be on, probe after probe, before it starts
  /// a recording. A conferencing app starts one at once.
  public var browserStartAfter: Duration
  /// When the browser call on now was first seen, while not recording.
  private var browserSince: ContinuousClock.Instant?
  /// Whether the recording on now ends with the meeting.
  private var meetingBound = false
  /// The grace the meeting last seen earns once it's gone.
  private var stopAfter: Duration
  /// The user just started a recording: the next probe binds it to the
  /// meeting if one is on.
  private var bindOnNextProbe = false
  /// The user stopped a recording mid-meeting: no start until that meeting ends.
  private var suppressed = false
  /// The meeting the last probe that saw one saw.
  private var lastMeeting: Meeting?
  /// When the browser call the user stopped in was first seen gone.
  private var suppressedMeetingGoneSince: ContinuousClock.Instant?
  private var meetingGoneSince: ContinuousClock.Instant?
  /// The uninterrupted stretch of mic release within the current meeting gap.
  private var releasedSince: ContinuousClock.Instant?

  public init(
    appStopAfter: Duration = .seconds(15),
    browserStopAfter: Duration = .seconds(60),
    browserStartAfter: Duration = .seconds(30)
  ) {
    self.appStopAfter = appStopAfter
    self.browserStopAfter = browserStopAfter
    self.browserStartAfter = browserStartAfter
    stopAfter = browserStopAfter
  }

  /// What meeting these microphone users mean, if any — an app over a
  /// browser when both hold the mic. `playing` is who's running audio output:
  /// a browser counts only if it's in both. Blurt's own capture is in neither
  /// list, so it never counts.
  public static func meeting(in bundleIDs: Set<String>, playing: Set<String>) -> Meeting? {
    if bundleIDs.contains(where: { $0.hasPrefix("us.zoom") }) || !bundleIDs.isDisjoint(with: conferencingBundleIDs) {
      return .app
    }
    // Browsers (`BrowserCatalog`): a tab can't be told apart from outside, so a
    // browser counts as a call only when it both holds the mic and plays audio —
    // a call's two-way audio, which voice search or a mic-test page doesn't
    // have — and starts a recording only once that has lasted
    // (`browserStartAfter`).
    let twoWay = bundleIDs.intersection(playing)
    return twoWay.contains { BrowserCatalog.isBrowser($0) } ? .browser : nil
  }

  /// One probe: what meeting is on (nil for none), whether Blurt is
  /// recording, whether the switch lets it start a recording, and whether one
  /// can start now (`canStart`: not while the last is still finishing).
  public mutating func probe(
    meeting: Meeting?,
    recording: Bool,
    autoStart: Bool,
    now: ContinuousClock.Instant,
    canStart: Bool = true,
    microphoneReleased: Bool = false
  ) -> Action {
    let meetingActive = meeting != nil
    if suppressed { endSuppressionIfMeetingEnded(meeting, now: now) }
    if let meeting {
      stopAfter = meeting == .app ? appStopAfter : browserStopAfter
      lastMeeting = meeting
    }
    if meeting != .browser || recording { browserSince = nil }
    guard recording else {
      meetingBound = false
      bindOnNextProbe = false
      resetMeetingGap()
      guard autoStart, let meeting, !suppressed else {
        return .noChange
      }
      return startIfDue(meeting, canStart: canStart, now: now)
    }
    if bindOnNextProbe {
      bindOnNextProbe = false
      meetingBound = meetingActive
    }
    guard meetingBound, !meetingActive else {
      resetMeetingGap()
      return .noChange
    }
    let since = meetingGoneSince ?? now
    meetingGoneSince = since
    // A confirmed mic release ends the first recording before a second call
    // in the same app can take it over. Output-only gaps keep the usual grace.
    if !microphoneReleased {
      releasedSince = nil
    } else if releasedSince == nil {
      releasedSince = now
    }
    let released = releasedSince.map { now - $0 >= .seconds(2) } ?? false
    guard released || now - since >= stopAfter else {
      return .noChange
    }
    meetingBound = false
    resetMeetingGap()
    return .stop
  }

  private mutating func resetMeetingGap() {
    meetingGoneSince = nil
    releasedSince = nil
  }

  /// Whether the meeting the user stopped a recording in has ended, given
  /// what this probe saw. A conferencing app lets go of the mic when its call
  /// ends, and only then; a browser tab can let go for a moment mid-call, so
  /// a browser call has ended only once it has been gone for its stop grace —
  /// or a conferencing app holds the mic, which is another meeting (#648).
  private mutating func endSuppressionIfMeetingEnded(_ meeting: Meeting?, now: ContinuousClock.Instant) {
    guard lastMeeting == .browser else {
      suppressed = meeting != nil
      return
    }
    switch meeting {
    case .browser:
      suppressedMeetingGoneSince = nil

    case .app:
      suppressed = false
      suppressedMeetingGoneSince = nil

    case nil:
      let since = suppressedMeetingGoneSince ?? now
      suppressedMeetingGoneSince = since
      if now - since >= browserStopAfter {
        suppressed = false
        suppressedMeetingGoneSince = nil
      }
    }
  }

  /// Not recording, with the switch on and `meeting` not declined: starts now
  /// for a conferencing app, once it has lasted for a browser call. A start
  /// it can't make yet (`canStart`) waits — not yet, not no: the clock and the
  /// meeting stay as they are.
  private mutating func startIfDue(_ meeting: Meeting, canStart: Bool, now: ContinuousClock.Instant) -> Action {
    if meeting == .browser {
      let since = browserSince ?? now
      browserSince = since
      guard now - since >= browserStartAfter else {
        return .noChange
      }
    }
    guard canStart else {
      return .noChange
    }
    browserSince = nil
    meetingBound = true
    return .start
  }

  /// The user started a recording: it ends with the meeting if one is on.
  public mutating func userStarted() {
    meetingBound = false  // mutate-ok: the next probe overwrites it before reading it
    bindOnNextProbe = true
    resetMeetingGap()
  }

  /// The user stopped (or a start failed): no auto-stop to do, and no restart
  /// until the meeting that's on — if one is — ends.
  public mutating func userStopped(meetingActive: Bool) {
    // A browser can go quiet while the user is pressing Stop. Keep the
    // same grace period, including the silence already observed before Stop.
    let browserGap = lastMeeting == .browser ? meetingGoneSince : nil
    suppressed = meetingActive || browserGap != nil
    suppressedMeetingGoneSince = browserGap
    meetingBound = false
    bindOnNextProbe = false
    resetMeetingGap()
  }
}
