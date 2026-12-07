#if os(macOS)
  // Recording with meetings: a probe every few seconds asks Core Audio whether
  // a meeting app holds the microphone (or a browser holds it and plays audio), and `MeetingAutoRecord`
  // turns that into starting and stopping a recording. It probes while the
  // "Auto-record meetings" switch is on, and during any recording — so one
  // started by hand in a meeting ends with it, switch or no switch. Split from
  // TranscriptsModel.swift for its length.
  @MainActor
  extension TranscriptsModel {
    /// Sets the switch, and starts the probe loop the first time.
    public func setAutoRecordMeetings(_ isOn: Bool) {
      autoRecordMeetings = isOn
      guard meetingProbe == nil else {
        return
      }
      meetingProbe = Task { [weak self] in
        while !Task.isCancelled {
          await self?.probeForMeeting()
          try? await Task.sleep(for: MeetingAutoRecord.probeInterval)
        }
      }
    }

    /// The user started a recording: if a meeting is on, it ends with it.
    func noteUserStartedRecording() {
      meetingPolicy.userStarted()
    }

    /// The user stopped or discarded a recording: an auto-started one isn't
    /// stopped again, and none restarts until a meeting that's on ends.
    func noteUserStoppedRecording() {
      meetingPolicy.userStopped(meetingActive: lastMeetingActive)
    }

    private func probeForMeeting() async {
      // Nothing to start or stop: leave Core Audio alone.
      guard autoRecordMeetings || isRecording else {
        return
      }
      // Synchronous Core Audio reads: off the main actor.
      let meeting = await Task.detached(priority: .utility) { [meetingInProgress] in meetingInProgress() }.value
      guard !Task.isCancelled else {
        return
      }
      lastMeetingActive = meeting != nil
      // A saved note, a file's progress or a failure on the page makes way
      // (`startRecording`); only a recording still finishing holds the start
      // off, to the next probe — a wait, never a decline.
      let action = meetingPolicy.probe(
        meeting: meeting, recording: isRecording, autoStart: autoRecordMeetings, now: .now, canStart: canRecord
      )
      switch action {
      case .start:
        startRecording(byUser: false)
        // It failed (no key, a recorder that won't start): the page says why,
        // and this meeting doesn't keep asking.
        if !isRecording { meetingPolicy.userStopped(meetingActive: true) }

      case .stop:
        stopRecording(byUser: false)

      case .noChange:
        break
      }
    }
  }
#endif
