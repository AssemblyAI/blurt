#if os(macOS)
  import Foundation
  import Testing

  @testable import BlurtEngine

  @MainActor
  struct MeetingStopDuringSilenceTests {
    @Test(
      "Stopping or discarding while a browser call is quiet prevents a restart when speech resumes",
      arguments: [false, true])
    func stoppedDuringSilence(discard: Bool) async throws {
      let fixture = try TranscriptsModelFixture()
      defer { fixture.removeDirectory() }
      let model = fixture.model
      model.autoRecordMeetings = true
      let start = ContinuousClock.now
      let browser: Set<String> = ["com.apple.Safari"]
      let call = MeetingAutoRecord.Observation(mic: browser, playing: browser)
      let quiet = MeetingAutoRecord.Observation(mic: browser, playing: [])
      model.handleMeeting(call, at: start)
      model.handleMeeting(call, at: start + .seconds(30))
      try #require(model.isRecording)
      model.handleMeeting(quiet, at: start + .seconds(35))
      try #require(model.isRecording)
      if discard {
        model.discardRecording()
      } else {
        model.stopRecording()
        try await waitUntil { model.state == .finished }
      }
      model.handleMeeting(call, at: start + .seconds(40))
      model.handleMeeting(call, at: start + .seconds(70))
      #expect(fixture.recorder.calls == ["start", "stop"])
      #expect(!model.isRecording)
      // A full minute away ends suppression. Another call can then start.
      model.handleMeeting(quiet, at: start + .seconds(75))
      model.handleMeeting(quiet, at: start + .seconds(135))
      model.handleMeeting(call, at: start + .seconds(140))
      model.handleMeeting(call, at: start + .seconds(170))
      #expect(model.isRecording)
      model.discardRecording()
    }
  }
#endif
