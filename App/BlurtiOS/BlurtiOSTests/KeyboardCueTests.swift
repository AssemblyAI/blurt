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
    let activeTap, lastConstraints;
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
        getUserMedia: async constraints => { lastConstraints = constraints; events.push("gum"); return stream; }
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

  @Test("first audio callback flushes 256 samples, plays pre-decoded start cue, and batches steady frames to 768")
  func fastFirstFrameAndStartCue() throws {
    let context = try capture(started: false)
    context.evaluateScript(
      """
      window.preloadCues("start", null);
      window.begin();
      """
    )
    #expect(events(context) == "gum,ctx,tap:256")
    #expect(context.evaluateScript("messages.length")?.toInt32() == 0)

    context.evaluateScript("fireAudio(256)")
    #expect(events(context) == "gum,ctx,tap:256,start")
    #expect(context.evaluateScript("messages.map(m => m.pcm.length).join(',')")?.toString() == "512")

    context.evaluateScript("fireAudio(256); fireAudio(256)")
    #expect(context.evaluateScript("messages.length")?.toInt32() == 1)
    context.evaluateScript("fireAudio(256)")
    #expect(context.evaluateScript("messages.map(m => m.pcm.length).join(',')")?.toString() == "512,1536")
  }

  @Test("the same loaded page can run consecutive recordings")
  func reusePageAcrossSessions() throws {
    let context = try capture()
    context.evaluateScript("window.finish('stop')")
    context.evaluateScript("player.onended()")
    context.evaluateScript("timers[200]()")
    #expect(events(context) == "gum,ctx,tap:256,disconnect,mute,stop,mic off,close")

    context.evaluateScript("events.length = 0; window.preloadCues('start', null); window.begin()")
    context.evaluateScript("fireAudio(256)")
    #expect(events(context) == "gum,ctx,tap:256,start")
    context.evaluateScript("window.finish()")
    #expect(events(context) == "gum,ctx,tap:256,start,disconnect,mic off,close")
  }

  @Test("a rapid second begin immediately cleans up a draining stop chime")
  func rapidRestartInterruptsStopChime() throws {
    let context = try capture()
    context.evaluateScript("let finished = false; window.finish('stop').then(() => finished = true)")
    #expect(events(context) == "gum,ctx,tap:256,disconnect,mute,stop")
    context.evaluateScript("window.begin()")
    #expect(events(context) == "gum,ctx,tap:256,disconnect,mute,stop,mic off,close,gum,ctx,tap:256")
    #expect(context.evaluateScript("finished && window.hasActiveCapture()")?.toBool() == true)
  }

  @Test("finishing before getUserMedia resolves releases tracks as soon as they arrive")
  func cancelDuringGetUserMedia() throws {
    let context = try capture(started: false)
    context.evaluateScript(
      """
      let resolveGum;
      navigator.mediaDevices.getUserMedia = () => new Promise(resolve => resolveGum = resolve);
      window.preloadCues("start", null);
      window.begin();
      window.finish();
      resolveGum(stream);
      """
    )
    #expect(events(context) == "ctx,close,mic off")
  }

  @Test
  func finishDisconnectsBeforePlayingAndClosesAfterPlayback() throws {
    let context = try capture(started: false)
    context.evaluateScript("window.preloadCues('start', null); window.begin()")
    context.evaluateScript("fireAudio(256)")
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
    context.evaluateScript("navigator.audioSession = {type: 'play-and-record'}")
    context.evaluateScript("let finished = false; window.finish('stop').then(() => finished = true)")
    #expect(events(context) == "gum,ctx,tap:256,disconnect,mute,stop")
    if duringDrain {
      context.evaluateScript("player.onended()")
      #expect(context.evaluateScript("200 in timers")?.toBool() == true)
    }
    context.evaluateScript("timers[1000]()")
    #expect(events(context) == "gum,ctx,tap:256,disconnect,mute,stop,mic off,close")
    #expect(context.evaluateScript("finished && navigator.audioSession.type === 'auto'")?.toBool() == true)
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
  func events(_ context: JSContext) -> String? {
    context.evaluateScript("events.join(',')")?.toString()
  }

  func capture(started: Bool = true) throws -> JSContext {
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
