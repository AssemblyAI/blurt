#if os(macOS)
  import Foundation
  import Testing

  @testable import BlurtEngine

  @Suite("Transcripts model: back-to-back meetings")
  @MainActor
  struct TranscriptsModelMeetingTests {
    private let disconnected = MeetingAutoRecord.Observation(mic: [], playing: [])
    private let zoom = MeetingAutoRecord.Observation(mic: ["us.zoom.xos"], playing: ["us.zoom.xos"])

    @Test(
      "two calls keep separate audio, sessions and Library entries",
      arguments: ["us.zoom.xos", "com.google.Chrome"], [3, 75]
    )
    func consecutiveCalls(app: String, gap: Int) async throws {
      // Leave the live transcript intact so each call's words can be checked.
      let fixture = try TranscriptsModelFixture(transcriber: .answering(""))
      defer { fixture.removeDirectory() }
      let model = fixture.model
      model.autoRecordMeetings = true
      let start = ContinuousClock.now
      let source = MeetingAutoRecord.Observation(mic: [app], playing: [app])
      let second = start + .seconds(60 + gap)
      model.handleMeeting(source, at: start)
      model.handleMeeting(source, at: start + .seconds(30))
      let first = try #require(fixture.session)
      fixture.recorder.feed(Data([1]))
      first.say("First meeting", order: 0)
      for offset in 60...62 {
        model.handleMeeting(disconnected, at: start + .seconds(offset))
      }
      try #require(model.state == .finishingRecording)

      // The next call arrives before the last turn has finished draining.
      model.handleMeeting(source, at: second)
      #expect(fixture.sessions.all.count == 1)
      try await waitUntil { model.state == .finished }
      let firstEntry = try #require(model.openEntry)
      model.handleMeeting(source, at: second + .seconds(5))
      model.handleMeeting(source, at: second + .seconds(30))
      try #require(model.isRecording)
      let next = try #require(fixture.session)
      #expect(next !== first)
      #expect(model.live.finals.isEmpty)
      fixture.recorder.feed(Data([2]))
      next.say("Second meeting", order: 0)
      model.handleMeeting(disconnected, at: second + .seconds(60))
      model.handleMeeting(disconnected, at: second + .seconds(62))
      try await waitUntil { model.state == .finished }

      let secondEntry = try #require(model.openEntry)
      #expect(fixture.recorder.calls == ["start", "stop", "start", "stop"])
      #expect(first.sent == [Data([1])])
      #expect(next.sent == [Data([2])])
      #expect(firstEntry.id != secondEntry.id)
      let urls = [secondEntry, firstEntry].compactMap(\.audioURL)
      #expect(Set(urls).count == 2)
      #expect(urls.allSatisfy { FileManager.default.fileExists(atPath: $0.path) })
      model.prepareForExit()
      let saved = fixture.saved()
      #expect(saved.map(\.id) == [secondEntry.id, firstEntry.id])
      #expect(saved.map(\.text) == ["Second meeting", "First meeting"])
    }

    @Test("a meeting starts no recording until the switch is on, and one the user stopped before it holds nothing off")
    func startingState() throws {
      let fixture = try TranscriptsModelFixture()
      defer { fixture.removeDirectory() }
      let model = fixture.model
      #expect(!model.liveTextLost)
      let start = ContinuousClock.now
      model.handleMeeting(zoom, at: start)
      model.handleMeeting(zoom, at: start + .seconds(30))
      #expect(!model.isRecording)

      let other = try TranscriptsModelFixture()
      defer { other.removeDirectory() }
      // Stopped before any probe has answered: no meeting was on to decline.
      other.model.startRecording()
      other.model.discardRecording()
      try startZoomRecording(in: other.model, at: start)
      other.model.discardRecording()
    }

    @Test("quiet speakers and a momentary mic interruption stay in one browser call")
    func browserSilence() throws {
      let fixture = try TranscriptsModelFixture()
      defer { fixture.removeDirectory() }
      let model = fixture.model
      model.autoRecordMeetings = true
      let start = ContinuousClock.now
      let chrome: Set<String> = ["com.google.Chrome"]
      let call = MeetingAutoRecord.Observation(mic: chrome, playing: chrome)
      let quiet = MeetingAutoRecord.Observation(mic: chrome, playing: [])
      model.handleMeeting(call, at: start)
      model.handleMeeting(call, at: start + .seconds(30))
      try #require(model.isRecording)
      model.handleMeeting(quiet, at: start + .seconds(40))
      model.handleMeeting(quiet, at: start + .seconds(70))
      model.handleMeeting(disconnected, at: start + .seconds(71))
      model.handleMeeting(call, at: start + .seconds(72))
      model.handleMeeting(disconnected, at: start + .seconds(75))
      model.handleMeeting(call, at: start + .seconds(76))
      #expect(fixture.recorder.calls == ["start"])
      #expect(model.isRecording)
      model.discardRecording()
    }

    private func startZoomRecording(in model: TranscriptsModel, at start: ContinuousClock.Instant) throws {
      model.autoRecordMeetings = true
      model.handleMeeting(zoom, at: start)
      try #require(model.isRecording)
    }

    @Test("a failed live session keeps recording until the meeting ends")
    func liveFailureKeepsRecording() async throws {
      let fixture = try TranscriptsModelFixture(transcriber: .answering(""))
      defer { fixture.removeDirectory() }
      let model = fixture.model
      let start = ContinuousClock.now
      try startZoomRecording(in: model, at: start)
      let first = try #require(fixture.session)
      first.say("First meeting", order: 0)
      try await waitUntil { !model.live.finals.isEmpty }
      first.fail()
      try await waitUntil { model.liveTextLost }

      model.handleMeeting(zoom, at: start + .seconds(10))
      #expect(model.isRecording)
      #expect(fixture.sessions.all.count == 1)
      #expect(fixture.recorder.calls == ["start"])

      // The meeting's end still ends it, and the next one records normally.
      model.handleMeeting(disconnected, at: start + .seconds(15))
      model.handleMeeting(disconnected, at: start + .seconds(20))
      try await waitUntil { model.state == .finished }
      #expect(fixture.recorder.calls == ["start", "stop"])
      model.handleMeeting(zoom, at: start + .seconds(30))
      #expect(model.isRecording)
      #expect(fixture.sessions.all.count == 2)
      model.discardRecording()
    }

    @Test("failed Core Audio probes are ignored instead of stopping an active meeting recording in 2 s")
    func failedProbeDoesNotStopRecording() throws {
      let fixture = try TranscriptsModelFixture()
      defer { fixture.removeDirectory() }
      let model = fixture.model
      let start = ContinuousClock.now
      try startZoomRecording(in: model, at: start)
      for offset in 1...10 {
        model.handleMeeting(.failed, at: start + .seconds(offset))
      }
      #expect(model.isRecording)
      #expect(fixture.recorder.calls == ["start"])
      model.discardRecording()
    }
  }
#endif
