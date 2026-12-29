import Dispatch
import Synchronization
import Testing

@Suite("Keyboard audio session handoff")
struct KeyboardAudioHandoffTests {
  private final class FakeSession: KeyboardAudioHandoff.SessionControl {
    struct State {
      var isOtherAudioPlaying: Bool
      var pauseCount = 0
      var notifyCount = 0
      var failPause = false
      var failNotify = false
    }

    struct FakeError: Error {}

    let state: Mutex<State>
    var isOtherAudioPlaying: Bool { state.withLock { $0.isOtherAudioPlaying } }

    init(isOtherAudioPlaying: Bool, failPause: Bool = false, failNotify: Bool = false) {
      state = Mutex(State(isOtherAudioPlaying: isOtherAudioPlaying, failPause: failPause, failNotify: failNotify))
    }

    func pauseOtherAudio() throws {
      let shouldThrow = state.withLock { current -> Bool in
        current.pauseCount += 1
        current.isOtherAudioPlaying = false
        return current.failPause
      }
      if shouldThrow { throw FakeError() }
    }

    func notifyOthersOnDeactivation() throws {
      let shouldThrow = state.withLock { current -> Bool in
        current.notifyCount += 1
        return current.failNotify
      }
      if shouldThrow { throw FakeError() }
    }
  }

  private func prepare(_ handoff: KeyboardAudioHandoff) async {
    await withCheckedContinuation { continuation in
      handoff.prepareForCapture { continuation.resume() }
    }
  }

  private func resume(_ handoff: KeyboardAudioHandoff) async {
    await withCheckedContinuation { continuation in
      handoff.resumeOtherAudioIfNeeded { continuation.resume() }
    }
  }

  @Test("pauses playing music before capture and notifies others to resume after dictation")
  func pausesAndResumesPlayingMusic() async {
    let fake = FakeSession(isOtherAudioPlaying: true)
    let handoff = KeyboardAudioHandoff(control: fake, resumeSettleDelay: .milliseconds(0))

    await prepare(handoff)
    #expect(fake.state.withLock { $0.pauseCount } == 1)
    #expect(fake.state.withLock { $0.notifyCount } == 0)

    // Rapid second start keeps interruption ownership without re-pausing.
    await prepare(handoff)
    #expect(fake.state.withLock { $0.pauseCount } == 1)

    await resume(handoff)
    #expect(fake.state.withLock { $0.notifyCount } == 1)

    // Subsequent resume calls are idempotent no-ops.
    await resume(handoff)
    #expect(fake.state.withLock { $0.notifyCount } == 1)
  }

  @Test("rapid restart during settle delay cancels pending resume and keeps interruption ownership")
  func rapidRestartCancelsDelayedResume() async {
    let fake = FakeSession(isOtherAudioPlaying: true)
    let handoff = KeyboardAudioHandoff(control: fake, resumeSettleDelay: .milliseconds(80))

    await prepare(handoff)
    #expect(fake.state.withLock { $0.pauseCount } == 1)

    // Start a delayed resume, then immediately begin a new capture before it fires.
    // Both enqueue onto the handoff's serial queue in FIFO order, so prepare
    // always runs after the resume timer is scheduled and cancels it.
    let (resumeFinished, continuation) = AsyncStream<Void>.makeStream()
    handoff.resumeOtherAudioIfNeeded {
      continuation.yield()
      continuation.finish()
    }
    await prepare(handoff)
    var iterator = resumeFinished.makeAsyncIterator()
    _ = await iterator.next()
    #expect(fake.state.withLock { $0.pauseCount } == 1)
    #expect(fake.state.withLock { $0.notifyCount } == 0)

    // Ending the second capture still resumes the music paused before the first.
    await resume(handoff)
    #expect(fake.state.withLock { $0.notifyCount } == 1)
  }

  @Test("skips reactivation if the user manually resumed external audio before deactivation")
  func skipsNotifyIfOtherAudioAlreadyPlaying() async {
    let fake = FakeSession(isOtherAudioPlaying: true)
    let handoff = KeyboardAudioHandoff(control: fake, resumeSettleDelay: .milliseconds(0))

    await prepare(handoff)
    fake.state.withLock { $0.isOtherAudioPlaying = true }

    await resume(handoff)
    #expect(fake.state.withLock { $0.notifyCount } == 0)
  }

  @Test(
    "respects initial playback state and tolerates session errors",
    arguments: [(false, false, 0, 0), (true, true, 1, 1)])
  func playbackStateAndErrors(
    playing: Bool, failCalls: Bool, expectedPauses: Int, expectedNotifies: Int
  ) async {
    let fake = FakeSession(isOtherAudioPlaying: playing, failPause: failCalls, failNotify: failCalls)
    let handoff = KeyboardAudioHandoff(control: fake, resumeSettleDelay: .milliseconds(0))

    await prepare(handoff)
    await resume(handoff)
    #expect(fake.state.withLock { $0.pauseCount } == expectedPauses)
    #expect(fake.state.withLock { $0.notifyCount } == expectedNotifies)
  }
}
