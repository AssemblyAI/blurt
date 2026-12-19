import Testing

@testable import BlurtEngine

/// The auto-record policy and what counts as a meeting.
@Suite("Meeting auto-record")
struct MeetingAutoRecordTests {
  private let start = ContinuousClock.now

  private func at(_ seconds: Int) -> ContinuousClock.Instant { start + .seconds(seconds) }

  /// A recording that runs through a conferencing call and long past its end
  /// without the policy asking for a stop: it isn't bound to the meeting.
  private func expectRunsOn(
    _ policy: inout MeetingAutoRecord, from offset: Int, sourceLocation: SourceLocation = #_sourceLocation
  ) {
    let actions = [
      policy.probe(meeting: .app, recording: true, autoStart: true, now: at(offset)),
      policy.probe(meeting: nil, recording: true, autoStart: true, now: at(offset + 10)),
      policy.probe(meeting: nil, recording: true, autoStart: true, now: at(offset + 200)),
    ]
    #expect(actions == [.noChange, .noChange, .noChange], sourceLocation: sourceLocation)
  }

  @Test("starts on the first probe that sees a meeting")
  func startsAtOnce() {
    var policy = MeetingAutoRecord()
    #expect(policy.probe(meeting: nil, recording: false, autoStart: true, now: at(0)) == .noChange)
    #expect(policy.probe(meeting: .app, recording: false, autoStart: true, now: at(5)) == .start)
  }

  @Test("a browser call starts a recording only once it's been on thirty seconds straight")
  func browserStartsLate() {
    var policy = MeetingAutoRecord()
    #expect(policy.probe(meeting: .browser, recording: false, autoStart: true, now: at(0)) == .noChange)
    #expect(policy.probe(meeting: .browser, recording: false, autoStart: true, now: at(25)) == .noChange)
    #expect(policy.probe(meeting: .browser, recording: false, autoStart: true, now: at(30)) == .start)
  }

  @Test("a browser that lets go of the mic before then starts nothing, and starts the clock over")
  func briefBrowserMicIgnored() {
    var policy = MeetingAutoRecord()
    #expect(policy.probe(meeting: .browser, recording: false, autoStart: true, now: at(0)) == .noChange)
    #expect(policy.probe(meeting: .browser, recording: false, autoStart: true, now: at(5)) == .noChange)
    #expect(policy.probe(meeting: nil, recording: false, autoStart: true, now: at(10)) == .noChange)
    #expect(policy.probe(meeting: .browser, recording: false, autoStart: true, now: at(35)) == .noChange)
    #expect(policy.probe(meeting: .browser, recording: false, autoStart: true, now: at(64)) == .noChange)
    #expect(policy.probe(meeting: .browser, recording: false, autoStart: true, now: at(65)) == .start)
  }

  @Test("a conferencing app taking over from a browser starts at once")
  func appOverridesBrowserWait() {
    var policy = MeetingAutoRecord()
    #expect(policy.probe(meeting: .browser, recording: false, autoStart: true, now: at(0)) == .noChange)
    #expect(policy.probe(meeting: .app, recording: false, autoStart: true, now: at(5)) == .start)
  }

  @Test("a browser meeting stops only after a minute gone straight; a return resets it")
  func hysteresis() {
    var policy = MeetingAutoRecord(browserStartAfter: .zero)
    #expect(policy.probe(meeting: .browser, recording: false, autoStart: true, now: at(0)) == .start)
    #expect(policy.probe(meeting: nil, recording: true, autoStart: true, now: at(10)) == .noChange)
    #expect(policy.probe(meeting: .browser, recording: true, autoStart: true, now: at(30)) == .noChange)
    #expect(policy.probe(meeting: nil, recording: true, autoStart: true, now: at(40)) == .noChange)
    #expect(policy.probe(meeting: nil, recording: true, autoStart: true, now: at(99)) == .noChange)
    #expect(policy.probe(meeting: nil, recording: true, autoStart: true, now: at(100)) == .stop)
  }

  @Test("Taking the mic back, even in silence, restarts the two-second release clock", arguments: [true, false])
  func interruptedRelease(playing: Bool) {
    var policy = MeetingAutoRecord(browserStartAfter: .zero)
    #expect(policy.probe(meeting: .browser, recording: false, autoStart: true, now: at(0)) == .start)
    func released(at second: Int) -> MeetingAutoRecord.Action {
      policy.probe(meeting: nil, recording: true, autoStart: true, now: at(second), microphoneReleased: true)
    }
    #expect(released(at: 1) == .noChange)
    #expect(policy.probe(meeting: playing ? .browser : nil, recording: true, autoStart: true, now: at(2)) == .noChange)
    #expect(released(at: 3) == .noChange)
    #expect(released(at: 4) == .noChange)
    #expect(released(at: 5) == .stop)
  }

  @Test("a conferencing app's meeting stops fifteen seconds after it lets go")
  func appStopsSooner() {
    var policy = MeetingAutoRecord()
    #expect(policy.probe(meeting: .app, recording: false, autoStart: true, now: at(0)) == .start)
    #expect(policy.probe(meeting: nil, recording: true, autoStart: true, now: at(10)) == .noChange)
    #expect(policy.probe(meeting: nil, recording: true, autoStart: true, now: at(24)) == .noChange)
    #expect(policy.probe(meeting: nil, recording: true, autoStart: true, now: at(25)) == .stop)
  }

  @Test("never stops a recording the user started")
  func leavesManualRecordings() {
    var policy = MeetingAutoRecord()
    #expect(policy.probe(meeting: nil, recording: true, autoStart: true, now: at(0)) == .noChange)
    #expect(policy.probe(meeting: nil, recording: true, autoStart: true, now: at(120)) == .noChange)
  }

  @Test("a stop partway through a browser gap keeps the original end of the grace period")
  func stopDuringGap() {
    var policy = MeetingAutoRecord(browserStartAfter: .zero)
    #expect(policy.probe(meeting: .browser, recording: false, autoStart: true, now: at(0)) == .start)
    #expect(policy.probe(meeting: nil, recording: true, autoStart: true, now: at(10)) == .noChange)
    #expect(policy.probe(meeting: nil, recording: true, autoStart: true, now: at(40)) == .noChange)
    policy.userStopped(meetingActive: false)
    #expect(policy.probe(meeting: nil, recording: false, autoStart: true, now: at(70)) == .noChange)
    #expect(policy.probe(meeting: .browser, recording: false, autoStart: true, now: at(75)) == .start)
  }

  @Test("a user stop mid-meeting holds off until that meeting ends")
  func userStopSuppresses() {
    var policy = MeetingAutoRecord()
    #expect(policy.probe(meeting: .app, recording: false, autoStart: true, now: at(0)) == .start)
    policy.userStopped(meetingActive: true)
    #expect(policy.probe(meeting: .app, recording: false, autoStart: true, now: at(5)) == .noChange)
    #expect(policy.probe(meeting: nil, recording: false, autoStart: true, now: at(10)) == .noChange)
    #expect(policy.probe(meeting: .app, recording: false, autoStart: true, now: at(15)) == .start)
  }

  @Test("a browser call's brief detection gap doesn't end user-stop suppression")
  func browserGapKeepsUserStopSuppression() {
    var policy = MeetingAutoRecord()
    #expect(policy.probe(meeting: .browser, recording: false, autoStart: true, now: at(0)) == .noChange)
    #expect(policy.probe(meeting: .browser, recording: false, autoStart: true, now: at(30)) == .start)
    policy.userStopped(meetingActive: true)
    #expect(policy.probe(meeting: .browser, recording: false, autoStart: true, now: at(35)) == .noChange)
    #expect(policy.probe(meeting: nil, recording: false, autoStart: true, now: at(40)) == .noChange)
    #expect(policy.probe(meeting: .browser, recording: false, autoStart: true, now: at(45)) == .noChange)
    #expect(policy.probe(meeting: .browser, recording: false, autoStart: true, now: at(75)) == .noChange)
  }

  @Test("a user stop in a browser call holds off until the call has been gone for its stop grace")
  func browserSuppressionEndsAfterStopGrace() {
    // Gone for a second short of the grace, then back: still that call.
    var short = stoppedInBrowserCall()
    #expect(short.probe(meeting: nil, recording: false, autoStart: true, now: at(40)) == .noChange)
    #expect(short.probe(meeting: nil, recording: false, autoStart: true, now: at(99)) == .noChange)
    #expect(short.probe(meeting: .browser, recording: false, autoStart: true, now: at(105)) == .noChange)
    #expect(short.probe(meeting: .browser, recording: false, autoStart: true, now: at(135)) == .noChange)
    // Gone for the whole grace: the next call starts a recording, once it has lasted.
    var whole = stoppedInBrowserCall()
    #expect(whole.probe(meeting: nil, recording: false, autoStart: true, now: at(40)) == .noChange)
    #expect(whole.probe(meeting: nil, recording: false, autoStart: true, now: at(100)) == .noChange)
    #expect(whole.probe(meeting: .browser, recording: false, autoStart: true, now: at(105)) == .noChange)
    #expect(whole.probe(meeting: .browser, recording: false, autoStart: true, now: at(135)) == .start)
    // Two gaps that add up to the grace aren't one: the call coming back resets the clock.
    var twice = stoppedInBrowserCall()
    #expect(twice.probe(meeting: nil, recording: false, autoStart: true, now: at(40)) == .noChange)
    #expect(twice.probe(meeting: .browser, recording: false, autoStart: true, now: at(45)) == .noChange)
    #expect(twice.probe(meeting: nil, recording: false, autoStart: true, now: at(50)) == .noChange)
    #expect(twice.probe(meeting: nil, recording: false, autoStart: true, now: at(105)) == .noChange)
    #expect(twice.probe(meeting: .browser, recording: false, autoStart: true, now: at(110)) == .noChange)
    #expect(twice.probe(meeting: .browser, recording: false, autoStart: true, now: at(140)) == .noChange)
  }

  @Test("a conferencing app's meeting after a browser call the user stopped in starts at once")
  func appMeetingEndsBrowserSuppression() {
    // Within the browser call's stop grace: back-to-back meetings.
    var afterGap = stoppedInBrowserCall()
    #expect(afterGap.probe(meeting: nil, recording: false, autoStart: true, now: at(40)) == .noChange)
    #expect(afterGap.probe(meeting: .app, recording: false, autoStart: true, now: at(50)) == .start)
    // With no probe between that saw neither.
    var straightOn = stoppedInBrowserCall()
    #expect(straightOn.probe(meeting: .app, recording: false, autoStart: true, now: at(40)) == .start)
    // A stop in the app's meeting then ends the way an app's does: the moment it lets go.
    var later = stoppedInBrowserCall()
    #expect(later.probe(meeting: nil, recording: false, autoStart: true, now: at(40)) == .noChange)
    #expect(later.probe(meeting: .app, recording: false, autoStart: true, now: at(45)) == .start)
    later.userStopped(meetingActive: true)
    #expect(later.probe(meeting: .app, recording: false, autoStart: true, now: at(200)) == .noChange)
    #expect(later.probe(meeting: nil, recording: false, autoStart: true, now: at(205)) == .noChange)
    #expect(later.probe(meeting: .app, recording: false, autoStart: true, now: at(210)) == .start)
  }

  /// A policy whose browser call started a recording at 30 s, which the user then stopped.
  private func stoppedInBrowserCall() -> MeetingAutoRecord {
    var policy = MeetingAutoRecord()
    #expect(policy.probe(meeting: .browser, recording: false, autoStart: true, now: at(0)) == .noChange)
    #expect(policy.probe(meeting: .browser, recording: false, autoStart: true, now: at(30)) == .start)
    policy.userStopped(meetingActive: true)
    return policy
  }

  @Test("a recording started by hand during a meeting ends with it, switch on or off")
  func userStartDuringMeetingBinds() {
    for autoStart in [true, false] {
      var policy = MeetingAutoRecord()
      policy.userStarted()
      #expect(policy.probe(meeting: .app, recording: true, autoStart: autoStart, now: at(0)) == .noChange)
      #expect(policy.probe(meeting: nil, recording: true, autoStart: autoStart, now: at(10)) == .noChange)
      #expect(policy.probe(meeting: nil, recording: true, autoStart: autoStart, now: at(70)) == .stop)
    }
  }

  @Test("a recording started by hand with no meeting on isn't ended by a call during it")
  func userStartWithoutMeetingStaysUnbound() {
    var policy = MeetingAutoRecord()
    policy.userStarted()
    #expect(policy.probe(meeting: nil, recording: true, autoStart: true, now: at(0)) == .noChange)
    #expect(policy.probe(meeting: .app, recording: true, autoStart: true, now: at(10)) == .noChange)
    #expect(policy.probe(meeting: nil, recording: true, autoStart: true, now: at(20)) == .noChange)
    #expect(policy.probe(meeting: nil, recording: true, autoStart: true, now: at(200)) == .noChange)
  }

  @Test("a recording it never saw start isn't ended with a meeting")
  func unannouncedRecordingStaysUnbound() {
    // Already on at the very first probe, with a meeting on.
    var fresh = MeetingAutoRecord()
    expectRunsOn(&fresh, from: 0)
    // Begun after a probe that saw no recording, with the switch off.
    var afterIdle = MeetingAutoRecord()
    #expect(afterIdle.probe(meeting: nil, recording: false, autoStart: false, now: at(0)) == .noChange)
    expectRunsOn(&afterIdle, from: 5)
  }

  @Test("once it has asked for a stop, or the user stopped, it asks for no further stop")
  func noStopAfterAStop() {
    var stopped = MeetingAutoRecord()
    #expect(stopped.probe(meeting: .app, recording: false, autoStart: true, now: at(0)) == .start)
    #expect(stopped.probe(meeting: nil, recording: true, autoStart: true, now: at(10)) == .noChange)
    #expect(stopped.probe(meeting: nil, recording: true, autoStart: true, now: at(25)) == .stop)
    // The recording is still on at the next probes: the stop isn't repeated.
    expectRunsOn(&stopped, from: 30)
    var stoppedByUser = MeetingAutoRecord()
    stoppedByUser.userStarted()
    stoppedByUser.userStopped(meetingActive: true)
    expectRunsOn(&stoppedByUser, from: 0)
  }

  @Test("a start it can't make yet waits for the next probe that can, rather than declining")
  func startWaitsWhileBusy() {
    var policy = MeetingAutoRecord()
    #expect(policy.probe(meeting: .app, recording: false, autoStart: true, now: at(0), canStart: false) == .noChange)
    #expect(policy.probe(meeting: .app, recording: false, autoStart: true, now: at(5), canStart: false) == .noChange)
    #expect(policy.probe(meeting: .app, recording: false, autoStart: true, now: at(10), canStart: true) == .start)
  }

  @Test("a browser call's clock runs on while a start waits")
  func browserClockRunsWhileWaiting() {
    var policy = MeetingAutoRecord()
    #expect(
      policy.probe(meeting: .browser, recording: false, autoStart: true, now: at(0), canStart: false) == .noChange
    )
    #expect(
      policy.probe(meeting: .browser, recording: false, autoStart: true, now: at(30), canStart: false) == .noChange
    )
    #expect(policy.probe(meeting: .browser, recording: false, autoStart: true, now: at(35), canStart: true) == .start)
  }

  @Test("a start that failed still holds off until that meeting ends")
  func failedStartStillSuppresses() {
    var policy = MeetingAutoRecord()
    #expect(policy.probe(meeting: .app, recording: false, autoStart: true, now: at(0)) == .start)
    // The model's answer to a start that didn't take (no key, a recorder that won't start).
    policy.userStopped(meetingActive: true)
    #expect(policy.probe(meeting: .app, recording: false, autoStart: true, now: at(5)) == .noChange)
  }

  @Test("with the switch off it never starts a recording")
  func switchOffNeverStarts() {
    var policy = MeetingAutoRecord()
    #expect(policy.probe(meeting: .app, recording: false, autoStart: false, now: at(0)) == .noChange)
  }

  @Test("meeting apps and two-way browser audio count; other mic users and Blurt don't")
  func whatCounts() {
    #expect(MeetingAutoRecord.meeting(in: ["us.zoom.xos"], playing: []) == .app)
    #expect(MeetingAutoRecord.meeting(in: ["us.zoom.CptHost"], playing: []) == .app)
    #expect(MeetingAutoRecord.meeting(in: ["com.microsoft.teams2", "com.apple.Music"], playing: []) == .app)
    #expect(MeetingAutoRecord.meeting(in: ["com.google.Chrome"], playing: ["com.google.Chrome"]) == .browser)
    #expect(MeetingAutoRecord.meeting(in: ["com.google.Chrome", "us.zoom.xos"], playing: []) == .app)
    #expect(MeetingAutoRecord.meeting(in: ["dev.alex.blurt", "com.apple.VoiceMemos"], playing: []) == nil)
    #expect(MeetingAutoRecord.meeting(in: [], playing: []) == nil)
  }

  @Test("a browser holding the mic but playing nothing isn't a call (#345)")
  func browserMicAloneDoesNotCount() {
    // Voice search, a getUserMedia test page, a site's mic prompt: input only.
    #expect(MeetingAutoRecord.meeting(in: ["com.google.Chrome"], playing: []) == nil)
    // Another app (or another browser) playing doesn't make it two-way.
    #expect(MeetingAutoRecord.meeting(in: ["com.google.Chrome"], playing: ["com.apple.Safari"]) == nil)
    #expect(MeetingAutoRecord.meeting(in: ["com.apple.Safari"], playing: ["com.apple.Music"]) == nil)
  }
}
