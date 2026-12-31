import Dispatch
import Synchronization
import Testing

@Suite("Keyboard audio resume")
struct KeyboardAudioResumeTests {
  private final class FakeSession: KeyboardAudioResume.SessionControl {
    struct State {
      var isOtherAudioPlaying: Bool
      var notifyCount = 0
      var failNotify = false
    }

    struct FakeError: Error {}

    let state: Mutex<State>
    var isOtherAudioPlaying: Bool { state.withLock { $0.isOtherAudioPlaying } }

    init(isOtherAudioPlaying: Bool, failNotify: Bool = false) {
      state = Mutex(State(isOtherAudioPlaying: isOtherAudioPlaying, failNotify: failNotify))
    }

    func notifyOthersToResume() throws {
      let shouldThrow = state.withLock { current -> Bool in
        current.notifyCount += 1
        return current.failNotify
      }
      if shouldThrow { throw FakeError() }
    }
  }

  private func begin(_ resume: KeyboardAudioResume) async {
    await withCheckedContinuation { continuation in
      resume.noteCaptureWillBegin { continuation.resume() }
    }
  }

  private func end(_ resume: KeyboardAudioResume) async {
    await withCheckedContinuation { continuation in
      resume.captureDidEnd { continuation.resume() }
    }
  }

  @Test("observes playing audio before capture without interrupting it and notifies others after capture ends")
  func observesAndResumesPlayingAudio() async {
    let fake = FakeSession(isOtherAudioPlaying: true)
    let resume = KeyboardAudioResume(control: fake, settleDelay: .milliseconds(0))

    await begin(resume)
    #expect(fake.state.withLock { $0.notifyCount } == 0)

    // Simulate WebKit pausing external audio while recording.
    fake.state.withLock { $0.isOtherAudioPlaying = false }

    // A second start before ending preserves resume ownership without notifying early.
    await begin(resume)
    #expect(fake.state.withLock { $0.notifyCount } == 0)

    await end(resume)
    #expect(fake.state.withLock { $0.notifyCount } == 1)

    // Subsequent end calls are idempotent no-ops.
    await end(resume)
    #expect(fake.state.withLock { $0.notifyCount } == 1)
  }

  @Test("rapid restart during settle delay cancels pending resume and keeps resume ownership")
  func rapidRestartCancelsDelayedResume() async {
    let fake = FakeSession(isOtherAudioPlaying: true)
    let resume = KeyboardAudioResume(control: fake, settleDelay: .milliseconds(80))

    await begin(resume)
    fake.state.withLock { $0.isOtherAudioPlaying = false }

    // Start a delayed resume, then immediately begin a new capture before it fires.
    // Both enqueue onto the coordinator's serial queue in FIFO order, so begin
    // always runs after the timer is scheduled and supersedes its generation.
    let (resumeFinished, continuation) = AsyncStream<Void>.makeStream()
    resume.captureDidEnd {
      continuation.yield()
      continuation.finish()
    }
    await begin(resume)
    var iterator = resumeFinished.makeAsyncIterator()
    _ = await iterator.next()
    #expect(fake.state.withLock { $0.notifyCount } == 0)

    // Ending the second capture still resumes the music paused by the first.
    await end(resume)
    #expect(fake.state.withLock { $0.notifyCount } == 1)
  }

  @Test("skips deactivation pulse if external audio is already playing again")
  func skipsNotifyIfOtherAudioAlreadyPlaying() async {
    let fake = FakeSession(isOtherAudioPlaying: true)
    let resume = KeyboardAudioResume(control: fake, settleDelay: .milliseconds(0))

    await begin(resume)
    // Leave isOtherAudioPlaying == true (e.g., user hit Play manually or OS already resumed it).
    await end(resume)
    #expect(fake.state.withLock { $0.notifyCount } == 0)
  }

  @Test(
    "respects initial playback state and tolerates session errors",
    arguments: [(false, false, 0), (true, true, 1)])
  func playbackStateAndErrors(
    initiallyPlaying: Bool, failNotify: Bool, expectedNotifies: Int
  ) async {
    let fake = FakeSession(isOtherAudioPlaying: initiallyPlaying, failNotify: failNotify)
    let resume = KeyboardAudioResume(control: fake, settleDelay: .milliseconds(0))

    await begin(resume)
    fake.state.withLock { $0.isOtherAudioPlaying = false }
    await end(resume)
    #expect(fake.state.withLock { $0.notifyCount } == expectedNotifies)
  }
}
