import Foundation
import JavaScriptCore
import Testing

/// Exercise the keyboard's actual script with an inert mic and a player
/// whose end event we control. No audio permission, speaker or network.
@MainActor
struct KeyboardCueTests {
  private static let mockHarness = """
    const window = this, events = [], messages = [], atob = value => value, btoa = value => value;
    window.webkit = {messageHandlers: {capture: {postMessage: value => messages.push(value)}}};
    let visibilitychange, activeTap;
    const document = {
      hidden: false,
      addEventListener(name, action) { visibilitychange = action; },
      removeEventListener(name, action) { if (visibilitychange === action) visibilitychange = null; }
    };
    const timers = {};
    function setTimeout(fn, ms) { timers[ms] = fn; return ms; }
    function clearTimeout(id) { delete timers[id]; }
    const track = {
      muted: false,
      set enabled(value) { if (!value) events.push("mute"); },
      stop() { events.push("mic off"); }
    };
    const stream = {getTracks: () => [track], getAudioTracks: () => [track]};
    const navigator = {
      mediaDevices: {
        getUserMedia: async () => { events.push("gum"); return stream; }
      }
    };
    let player;
    class AudioContext {
      sampleRate = 16000;
      constructor() { events.push("ctx"); }
      createMediaStreamSource() { return {connect() {}}; }
      createScriptProcessor(size) {
        events.push("tap:" + size);
        activeTap = {connect() {}, disconnect() { events.push("disconnect"); }};
        return activeTap;
      }
      createGain() { return {gain: {}, connect() {}}; }
      async decodeAudioData(bytes) { return String.fromCharCode(...new Uint8Array(bytes)); }
      createBufferSource() {
        player = {connect: gain => gain, start() { events.push(this.buffer); }};
        return player;
      }
      resume() {}
      close() { events.push("close"); }
    }
    function fireAudio(length) {
      const samples = new Float32Array(length);
      samples[0] = 0.5;
      activeTap.onaudioprocess({inputBuffer: {getChannelData: () => samples}});
    }
    """

  @Test("loading the page warm leaves the microphone and audio context untouched")
  func idlePageLeavesMicrophoneOff() throws {
    let context = try capture(started: false)
    #expect(events(context)?.isEmpty == true)
    #expect(context.evaluateScript("window.hasActiveCapture()")?.toBool() == false)
  }

  @Test("first audio callback flushes 256 samples, plays pre-decoded start cue, and batches steady frames to 1024")
  func fastFirstFrameAndStartCue() throws {
    let context = try capture(started: false)
    context.evaluateScript(
      """
      navigator.wakeLock = {request: async type => {
        events.push(type);
        return {release: async () => events.push("released")};
      }};
      window.begin("start");
      """
    )
    #expect(events(context) == "gum,ctx,tap:256")
    #expect(context.evaluateScript("messages.length")?.toInt32() == 0)

    context.evaluateScript("fireAudio(256)")
    #expect(events(context) == "gum,ctx,tap:256,screen,start")
    #expect(context.evaluateScript("messages.map(m => m.pcm.length).join(',')")?.toString() == "512")

    context.evaluateScript("fireAudio(256); fireAudio(256); fireAudio(256)")
    #expect(context.evaluateScript("messages.length")?.toInt32() == 1)
    context.evaluateScript("fireAudio(256)")
    #expect(context.evaluateScript("messages.map(m => m.pcm.length).join(',')")?.toString() == "512,2048")
  }

  @Test("the same loaded page can run consecutive recordings and wake locks")
  func reusePageAcrossSessions() throws {
    let context = try capture()
    requestWakeLock(context)
    context.evaluateScript("window.finish('stop')")
    context.evaluateScript("player.onended()")
    context.evaluateScript("timers[200]()")
    #expect(events(context) == "gum,ctx,tap:256,screen,released,disconnect,mute,stop,mic off,close")

    context.evaluateScript("events.length = 0; window.begin('start')")
    context.evaluateScript("fireAudio(256)")
    #expect(events(context) == "gum,ctx,tap:256,screen,start")
    context.evaluateScript("window.finish()")
    #expect(events(context) == "gum,ctx,tap:256,screen,start,released,disconnect,mic off,close")
  }

  @Test("a rapid second begin immediately cleans up a draining stop chime")
  func rapidRestartInterruptsStopChime() throws {
    let context = try capture()
    context.evaluateScript("let finished = false; window.finish('stop').then(() => finished = true)")
    #expect(events(context) == "gum,ctx,tap:256,disconnect,mute,stop")
    context.evaluateScript("window.begin()")
    #expect(events(context) == "gum,ctx,tap:256,disconnect,mute,stop,mic off,close,gum,ctx,tap:256")
    #expect(context.evaluateScript("finished")?.toBool() == true)
    #expect(context.evaluateScript("window.hasActiveCapture()")?.toBool() == true)
  }

  @Test("finishing before getUserMedia resolves releases tracks as soon as they arrive")
  func cancelDuringGetUserMedia() throws {
    let context = try capture(started: false)
    context.evaluateScript(
      """
      let resolveGum;
      navigator.mediaDevices.getUserMedia = () => new Promise(resolve => resolveGum = resolve);
      window.begin("start");
      window.finish();
      resolveGum(stream);
      """
    )
    #expect(events(context) == "mic off")
  }

  @Test("the recording releases its screen wake lock once, before the stop cue")
  func screenWakeLock() throws {
    let context = try capture()
    requestWakeLock(context)
    context.evaluateScript("window.finish('stop'); window.finish(); window.keepAwake()")
    #expect(events(context) == "gum,ctx,tap:256,screen,released,disconnect,mute,stop")
  }

  @Test("a temporarily hidden recording reacquires one wake lock when visible")
  func visibleAgain() throws {
    let context = try capture()
    requestWakeLock(context)
    context.evaluateScript("document.hidden = true; grant.onrelease(); visibilitychange()")
    #expect(events(context) == "gum,ctx,tap:256,screen")
    context.evaluateScript("document.hidden = false; visibilitychange(); visibilitychange()")
    #expect(events(context) == "gum,ctx,tap:256,screen,screen")
    context.evaluateScript("window.finish(); visibilitychange?.()")
    #expect(events(context) == "gum,ctx,tap:256,screen,screen,released,disconnect,mic off,close")
  }

  @Test("an unexpected wake lock release retries only while still recording")
  func interruptedWakeLock() throws {
    let context = try capture()
    requestWakeLock(context)
    context.evaluateScript("grant.onrelease(); timers[1000]()")
    #expect(events(context) == "gum,ctx,tap:256,screen,screen")
    context.evaluateScript("grant.onrelease(); window.finish()")
    #expect(context.evaluateScript("1000 in timers")?.toBool() == false)
    #expect(events(context) == "gum,ctx,tap:256,screen,screen,disconnect,mic off,close")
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
    #expect(events(context) == "gum,ctx,tap:256,disconnect,mic off,close,released")
  }

  @Test("a recording started during an old wake-lock request gets its own lock", arguments: [false, true])
  func restartWhileWakeLockPending(denied: Bool) throws {
    let context = try capture()
    context.evaluateScript(
      """
      let requests = 0, resolveOld, rejectOld, oldReleases = 0, newReleases = 0;
      navigator.wakeLock = {request: () => {
        if (++requests === 1) {
          return new Promise((resolve, reject) => { resolveOld = resolve; rejectOld = reject; });
        }
        return Promise.resolve({release: async () => { newReleases++; }});
      }};
      fireAudio(256);
      """
    )
    #expect(context.evaluateScript("requests")?.toInt32() == 1)
    context.evaluateScript("window.finish(); window.begin()")
    context.evaluateScript("fireAudio(256)")
    #expect(context.evaluateScript("requests")?.toInt32() == 1)
    if denied {
      context.evaluateScript("rejectOld(Error())")
    } else {
      context.evaluateScript("resolveOld({release: async () => { oldReleases++; }})")
    }
    #expect(context.evaluateScript("requests")?.toInt32() == 2)
    #expect(context.evaluateScript("oldReleases")?.toInt32() == (denied ? 0 : 1))
    #expect(context.evaluateScript("newReleases")?.toInt32() == 0)
    context.evaluateScript("window.finish()")
    #expect(context.evaluateScript("newReleases")?.toInt32() == 1)
    #expect(context.exception == nil)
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
    #expect(events(context) == "gum,ctx,tap:256,unsupported,denied")
    context.evaluateScript("window.finish()")
    #expect(events(context) == "gum,ctx,tap:256,unsupported,denied,disconnect,mic off,close")
  }

  @Test
  func finishDisconnectsBeforePlayingAndClosesAfterPlayback() throws {
    let context = try capture()
    context.evaluateScript("window.chime('start')")
    #expect(events(context) == "gum,ctx,tap:256,start")
    context.evaluateScript("player.onended(); window.finish('stop')")
    #expect(events(context) == "gum,ctx,tap:256,start,disconnect,mute,stop")
    context.evaluateScript("window.finish('duplicate'); player.onended()")
    #expect(events(context) == "gum,ctx,tap:256,start,disconnect,mute,stop")
    context.evaluateScript("timers[200]()")
    #expect(events(context) == "gum,ctx,tap:256,start,disconnect,mute,stop,mic off,close")
    #expect(context.evaluateScript("1000 in timers")?.toBool() == false)
  }

  @Test("a stalled stop cue or drain settles finish and restores audio mode", arguments: [false, true])
  func stalledPlaybackClosesSession(duringDrain: Bool) throws {
    let context = try capture()
    context.evaluateScript(
      """
      navigator.audioSession = {type: "play-and-record"};
      let finished = false;
      window.finish('stop').then(() => finished = true);
      """
    )
    #expect(events(context) == "gum,ctx,tap:256,disconnect,mute,stop")
    if duringDrain {
      context.evaluateScript("player.onended()")
      #expect(context.evaluateScript("200 in timers")?.toBool() == true)
    }
    context.evaluateScript("timers[1000]()")
    #expect(events(context) == "gum,ctx,tap:256,disconnect,mute,stop,mic off,close")
    #expect(context.evaluateScript("finished")?.toBool() == true)
    #expect(context.evaluateScript("navigator.audioSession.type")?.toString() == "auto")
    context.evaluateScript("timers[200]?.()")
    #expect(events(context) == "gum,ctx,tap:256,disconnect,mute,stop,mic off,close")
  }

  @Test
  func failedCueReleasesAndCloses() throws {
    let context = try capture()
    context.evaluateScript("window.chime = async () => { throw Error() }; window.finish('stop').catch(() => {})")
    #expect(events(context) == "gum,ctx,tap:256,disconnect,mute,mic off,close")
  }

  @Test
  func silentSelectionAndLateStart() throws {
    let context = try capture()
    context.evaluateScript("window.finish(); window.chime('late')")
    #expect(events(context) == "gum,ctx,tap:256,disconnect,mic off,close")
  }
}

extension KeyboardCueTests {
  @Test("Bluetooth output latency extends stop-cue drain before closing the audio context")
  func highOutputLatencyExtendsDrain() throws {
    let context = try capture(started: false)
    context.evaluateScript(
      """
      AudioContext.prototype.baseLatency = 0.02;
      AudioContext.prototype.outputLatency = 0.18;
      window.begin("start", "stop");
      """
    )
    context.evaluateScript("window.finish('stop')")
    #expect(events(context) == "gum,ctx,tap:256,disconnect,mute,stop")
    context.evaluateScript("player.onended()")
    #expect(context.evaluateScript("320 in timers")?.toBool() == true)
    context.evaluateScript("timers[320]()")
    #expect(events(context) == "gum,ctx,tap:256,disconnect,mute,stop,mic off,close")
  }

  @Test("closing a session resets navigator.audioSession.type back to auto without clobbering a rapid restart")
  func audioSessionResetsAfterFinish() throws {
    let context = try capture(started: false)
    context.evaluateScript(
      """
      let audioSessionType = "auto";
      navigator.audioSession = {
        get type() { return audioSessionType; },
        set type(value) { audioSessionType = value; events.push("audio:" + value); }
      };
      window.begin();
      """
    )
    #expect(context.evaluateScript("navigator.audioSession.type")?.toString() == "play-and-record")

    // With a stop cue, play-and-record stays active until the chime drains, then resets to auto.
    context.evaluateScript("window.finish('stop')")
    #expect(context.evaluateScript("navigator.audioSession.type")?.toString() == "play-and-record")
    context.evaluateScript("player.onended()")
    context.evaluateScript("timers[200]()")
    #expect(context.exception == nil)
    #expect(context.evaluateScript("navigator.audioSession.type")?.toString() == "auto")

    // Silent stop resets immediately.
    context.evaluateScript("window.begin(); window.finish()")
    #expect(context.evaluateScript("navigator.audioSession.type")?.toString() == "auto")

    // Rapid restart during an async graph.close() must not let the previous close reset to auto.
    context.evaluateScript(
      """
      let resolveClose;
      AudioContext.prototype.close = function() {
        events.push("close");
        return new Promise(resolve => { resolveClose = resolve; });
      };
      window.begin();
      window.finish();
      window.begin();
      resolveClose();
      """
    )
    #expect(context.evaluateScript("navigator.audioSession.type")?.toString() == "play-and-record")
  }

  @Test("cancelling during getUserMedia resets navigator.audioSession.type back to auto")
  func cancelDuringGetUserMediaResetsAudioSession() throws {
    let context = try capture(started: false)
    context.evaluateScript(
      """
      let resolveGum;
      navigator.audioSession = {type: "auto"};
      navigator.mediaDevices.getUserMedia = () => new Promise(resolve => resolveGum = resolve);
      window.begin("start");
      """
    )
    #expect(context.evaluateScript("navigator.audioSession.type")?.toString() == "play-and-record")
    context.evaluateScript("window.finish(); resolveGum(stream)")
    #expect(context.evaluateScript("navigator.audioSession.type")?.toString() == "auto")
    #expect(events(context) == "mic off")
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
    #expect(events(context)?.hasSuffix(",screen") == true)
  }

  @Test("non-finite audio samples are clamped to zero instead of sending NaN level")
  func nonFiniteSamplesYieldFiniteLevel() throws {
    let context = try capture()
    context.evaluateScript(
      """
      const bad = new Float32Array(256);
      bad[0] = NaN;
      bad[1] = Infinity;
      bad[2] = -Infinity;
      activeTap.onaudioprocess({inputBuffer: {getChannelData: () => bad}});
      """
    )
    #expect(context.exception == nil)
    #expect(context.evaluateScript("messages.length")?.toInt32() == 1)
    #expect(context.evaluateScript("Number.isFinite(messages[0].level)")?.toBool() == true)
    #expect(context.evaluateScript("messages[0].level")?.toDouble() == 0)
  }

  private func events(_ context: JSContext) -> String? {
    context.evaluateScript("events.join(',')")?.toString()
  }

  private func capture(started: Bool = true) throws -> JSContext {
    let context = try #require(JSContext())
    context.evaluateScript(Self.mockHarness)
    let script = try #require(KeyboardCapturePage.html.components(separatedBy: "<script>").last)
    let source = try #require(script.components(separatedBy: "</script>").first)
    context.evaluateScript(source)
    #expect(context.exception == nil)
    if started {
      context.evaluateScript("window.begin()")
      #expect(context.exception == nil)
    }
    return context
  }
}
