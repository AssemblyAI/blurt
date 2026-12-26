#if os(macOS)
  import Foundation
  import Synchronization

  @testable import BlurtEngine

  /// A `TranscriptsModel` on doubles only, in a test's own directory: no
  /// network, no microphone, no audio out, and never the user's history or
  /// Recordings folder. Keeps each double so a test can drive it and read
  /// what the model did with it.
  @MainActor
  struct TranscriptsModelFixture {
    /// The live sessions the model opened, oldest first.
    final class Sessions: Sendable {
      private let made = Mutex<[StubLiveSession]>([])

      var all: [StubLiveSession] { made.withLock { $0 } }

      func make() -> StubLiveSession {
        let fresh = StubLiveSession()
        made.withLock { $0.append(fresh) }
        return fresh
      }
    }

    let model: TranscriptsModel
    let recorder: StubRecordingCapture
    let transcriber: StubFileTranscriber
    let chat: ScriptedTranscriptChat
    let player: StubClipPlayer
    let sessions: Sessions
    let directory: URL

    /// The session of the latest recording.
    var session: StubLiveSession? { sessions.all.last }

    /// Where the model's history is saved.
    var storeURL: URL { directory.appending(path: "history.json") }

    /// A fixture in a fresh directory of its own, with `saved` already in its
    /// history file. `removeDirectory()` when the test ends.
    init(
      saved: [SavedTranscript] = [],
      apiKey: String? = "key",
      transcriber: StubFileTranscriber = .answering("Speaker A: Hi.\n\nSpeaker B: Hey.", plain: "Hi. Hey."),
      recorder: StubRecordingCapture = StubRecordingCapture(),
      chat: ScriptedTranscriptChat = ScriptedTranscriptChat()
    ) throws {
      let scratch = FileManager.default.temporaryDirectory.appending(
        path: "TranscriptsModelTests-\(UUID().uuidString)", directoryHint: .isDirectory
      )
      try FileManager.default.createDirectory(at: scratch, withIntermediateDirectories: true)
      if !saved.isEmpty { try TranscriptStore(url: scratch.appending(path: "history.json")).save(saved) }
      self.directory = scratch
      self.recorder = recorder
      self.transcriber = transcriber
      self.chat = chat
      let clipPlayer = StubClipPlayer()
      let opened = Sessions()
      self.player = clipPlayer
      self.sessions = opened
      let llm = TranscriptLLM(gateway: GatewayConnection(chat))
      // No meeting is ever on: the probe stays out of every suite but its own.
      let noMeeting: @Sendable () -> MeetingAutoRecord.Observation = { .init(mic: [], playing: []) }
      model = TranscriptsModel(
        apiKey: { apiKey },
        transcriber: transcriber,
        llm: llm,
        store: TranscriptStore(url: scratch.appending(path: "history.json")),
        recorder: recorder,
        liveSession: { _ in opened.make() },
        recordingsDirectory: scratch.appending(path: "Recordings", directoryHint: .isDirectory),
        player: clipPlayer,
        reader: TextReader(speaker: LevelSpeaker(levels: 1)),
        meetingObservation: noMeeting
      )
    }

    /// A fixture whose every transcription fails — once `gate` lets it.
    static func failing(at gate: AsyncGate) throws -> Self {
      try Self(transcriber: StubFileTranscriber(gate: gate) { _ in throw URLError(.notConnectedToInternet) })
    }

    /// A file of "audio" in the test's directory, for the model to transcribe.
    func audioFile(named name: String = "call.m4a") throws -> URL {
      let url = directory.appending(path: name)
      try Data("audio bytes".utf8).write(to: url)
      return url
    }

    /// Removes the directory and everything the model wrote there.
    func removeDirectory() {
      try? FileManager.default.removeItem(at: directory)
    }

    /// The history as saved on disk.
    func saved() -> [SavedTranscript] {
      TranscriptStore(url: storeURL).load()
    }

    /// Starts a recording and delivers one settled turn with `heard`.
    func recordAndHear(_ heard: String) async throws -> StubLiveSession {
      model.startRecording()
      guard let liveSession = session else {
        throw URLError(.unknown)
      }
      liveSession.say(heard, order: 0)
      try await waitUntil { !model.live.finals.isEmpty }
      return liveSession
    }
  }
#endif
