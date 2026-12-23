import Foundation
import JavaScriptCore
import Testing

/// Exercise the keyboard's actual script with an inert mic and a player
/// whose end event we control. No audio permission, speaker or network.
@MainActor
struct KeyboardCueTests {
  @Test("the recording releases its screen wake lock once, before the stop cue")
  func screenWakeLock() throws {
    let context = try capture()
    requestWakeLock(context)
    context.evaluateScript("window.finish('stop'); window.finish(); window.keepAwake()")
    #expect(events(context) == "screen,released,disconnect,mute,stop")
  }

  @Test("a temporarily hidden recording reacquires one wake lock when visible")
  func visibleAgain() throws {
    let context = try capture()
    requestWakeLock(context)
    context.evaluateScript("document.hidden = true; grant.onrelease(); visibilitychange()")
    #expect(events(context) == "screen")
    context.evaluateScript("document.hidden = false; visibilitychange(); visibilitychange()")
    #expect(events(context) == "screen,screen")
    context.evaluateScript("window.finish(); visibilitychange?.()")
    #expect(events(context) == "screen,screen,released,disconnect,mic off,close")
  }

  @Test("an unexpected wake lock release retries only while still recording")
  func interruptedWakeLock() throws {
    let context = try capture()
    requestWakeLock(context)
    context.evaluateScript("grant.onrelease(); timers[1000]()")
    #expect(events(context) == "screen,screen")
    context.evaluateScript("grant.onrelease(); window.finish()")
    #expect(context.evaluateScript("1000 in timers")?.toBool() == false)
    #expect(events(context) == "screen,screen,disconnect,mic off,close")
  }

  @Test("a wake lock granted after cancellation is immediately released")
  func lateWakeLock() throws {
    let context = try capture()
    context.evaluateScript(
      """
      let grant;
      navigator.wakeLock = {request: () => new Promise(resolve => grant = resolve)};
      window.keepAwake();
      window.finish();
      grant({release: async () => events.push("released")})
      """
    )
    #expect(events(context) == "disconnect,mic off,close,released")
  }

  @Test("missing or denied screen wake locks leave the recording alone")
  func unavailableWakeLock() throws {
    let context = try capture()
    context.evaluateScript(
      """
      window.keepAwake().then(() => events.push("unsupported"));
      navigator.wakeLock = {request: async () => { throw Error(); }};
      window.keepAwake().then(() => events.push("denied"))
      """
    )
    #expect(events(context) == "unsupported,denied")
    context.evaluateScript("window.finish()")
    #expect(events(context) == "unsupported,denied,disconnect,mic off,close")
  }

  @Test
  func finishDisconnectsBeforePlayingAndClosesAfterPlayback() throws {
    let context = try capture()
    context.evaluateScript("window.chime('start')")
    #expect(events(context) == "start")
    context.evaluateScript("player.onended(); window.finish('stop')")
    #expect(events(context) == "start,disconnect,mute,stop")
    context.evaluateScript("window.finish('duplicate'); player.onended()")
    #expect(events(context) == "start,disconnect,mute,stop")
    context.evaluateScript("timers[80]()")
    #expect(events(context) == "start,disconnect,mute,stop,mic off,close")
    #expect(context.evaluateScript("600 in timers")?.toBool() == false)
  }

  @Test
  func stalledPlaybackReleasesMutedMicrophone() throws {
    let context = try capture()
    context.evaluateScript("window.finish('stop')")
    #expect(events(context) == "disconnect,mute,stop")
    context.evaluateScript("timers[600]()")
    #expect(events(context) == "disconnect,mute,stop,mic off")
  }

  @Test
  func failedCueReleasesAndCloses() throws {
    let context = try capture()
    context.evaluateScript("window.chime = async () => { throw Error() }; window.finish('stop').catch(() => {})")
    #expect(events(context) == "disconnect,mute,mic off,close")
  }

  @Test
  func silentSelectionAndLateStart() throws {
    let context = try capture()
    context.evaluateScript("window.finish(); window.chime('late')")
    #expect(events(context) == "disconnect,mic off,close")
  }

  private func requestWakeLock(_ context: JSContext) {
    context.evaluateScript(
      """
      let grant;
      navigator.wakeLock = {request: async type => {
        events.push(type);
        return grant = {release: async () => events.push("released")};
      }};
      window.keepAwake()
      """
    )
    #expect(events(context) == "screen")
  }

  private func events(_ context: JSContext) -> String? {
    context.evaluateScript("events.join(',')")?.toString()
  }

  private func capture() throws -> JSContext {
    let context = try #require(JSContext())
    context.evaluateScript(
      """
      const window = this, events = [], atob = value => value;
      let visibilitychange;
      const document = {
        hidden: false,
        addEventListener(name, action) { visibilitychange = action; },
        removeEventListener(name, action) { if (visibilitychange === action) visibilitychange = null; }
      };
      const timers = {};
      function setTimeout(fn, ms) { timers[ms] = fn; return ms; }
      function clearTimeout(id) { delete timers[id]; }
      const track = {
        set enabled(value) { if (!value) events.push("mute"); },
        stop() { events.push("mic off"); }
      };
      const stream = {getTracks: () => [track], getAudioTracks: () => [track]};
      const navigator = {mediaDevices: {getUserMedia: async () => stream}};
      let player;
      class AudioContext {
        sampleRate = 16000;
        createMediaStreamSource() { return {connect() {}}; }
        createScriptProcessor() { return {connect() {}, disconnect() {events.push("disconnect");}}; }
        createGain() { return {gain: {}, connect() {}}; }
        async decodeAudioData(bytes) { return String.fromCharCode(...new Uint8Array(bytes)); }
        createBufferSource() {
          player = {connect: gain => gain, start() {events.push(this.buffer);}};
          return player;
        }
        resume() {}
        close() { events.push("close"); }
      }
      """
    )
    let script = try #require(KeyboardCapturePage.html.components(separatedBy: "<script>").last)
    let source = try #require(script.components(separatedBy: "</script>").first)
    context.evaluateScript(source)
    #expect(context.exception == nil)
    return context
  }
}
