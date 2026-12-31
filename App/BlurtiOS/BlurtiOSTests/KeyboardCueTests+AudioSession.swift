import JavaScriptCore
import Testing

extension KeyboardCueTests {
  @Test("preloaded cues work with zero-argument begin and finish(true), and capture keeps WebKit's voice processing")
  func preloadedCuesAndVoiceProcessing() throws {
    let context = try capture(started: false)
    context.evaluateScript("window.preloadCues('start', 'stop'); window.begin()")
    #expect(events(context) == "gum,ctx,tap:256")
    let keepsProcessing = context.evaluateScript(
      """
      lastConstraints.audio.channelCount === 1
        && lastConstraints.audio.echoCancellation !== false
        && lastConstraints.audio.noiseSuppression !== false
        && lastConstraints.audio.autoGainControl !== false
      """
    )
    #expect(keepsProcessing?.toBool() == true)
    context.evaluateScript("fireAudio(256)")
    #expect(events(context) == "gum,ctx,tap:256,start")
    context.evaluateScript("window.finish(true)")
    #expect(events(context) == "gum,ctx,tap:256,start,disconnect,mute,stop")
    context.evaluateScript("player.onended()")
    context.evaluateScript("timers[200]()")
    #expect(events(context) == "gum,ctx,tap:256,start,disconnect,mute,stop,mic off,close")
  }

  @Test("Bluetooth output latency extends stop-cue drain before closing the audio context")
  func highOutputLatencyExtendsDrain() throws {
    let context = try capture(started: false)
    context.evaluateScript(
      """
      AudioContext.prototype.baseLatency = 0.02;
      AudioContext.prototype.outputLatency = 0.18;
      window.preloadCues("start", "stop");
      window.begin();
      """
    )
    context.evaluateScript("window.finish('stop')")
    #expect(events(context) == "gum,ctx,tap:256,disconnect,mute,stop")
    context.evaluateScript("player.onended()")
    #expect(context.evaluateScript("320 in timers")?.toBool() == true)
    context.evaluateScript("timers[320]()")
    #expect(events(context) == "gum,ctx,tap:256,disconnect,mute,stop,mic off,close")
  }

  @Test(
    "closing a session resets navigator.audioSession.type before AudioContext.close without clobbering a rapid restart"
  )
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

    // With a stop cue, play-and-record stays active until the chime drains, then resets
    // to auto BEFORE AudioContext.close() so WebKit's MediaSessionManageriOS deactivates
    // the GPU process's AVAudioSession instead of skipping deactivation.
    context.evaluateScript("window.finish('stop')")
    #expect(context.evaluateScript("navigator.audioSession.type")?.toString() == "play-and-record")
    context.evaluateScript("player.onended()")
    context.evaluateScript("timers[200]()")
    #expect(context.exception == nil)
    #expect(context.evaluateScript("navigator.audioSession.type")?.toString() == "auto")
    #expect(events(context)?.contains("mic off,audio:auto,close") == true)

    // Silent stop resets before close immediately.
    context.evaluateScript("events.length = 0; window.begin()")
    context.evaluateScript("window.finish()")
    #expect(context.evaluateScript("navigator.audioSession.type")?.toString() == "auto")
    #expect(events(context)?.contains("mic off,audio:auto,close") == true)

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
      window.preloadCues("start", null);
      window.begin();
      """
    )
    #expect(context.evaluateScript("navigator.audioSession.type")?.toString() == "play-and-record")
    context.evaluateScript("window.finish(); resolveGum(stream)")
    #expect(context.evaluateScript("navigator.audioSession.type")?.toString() == "auto")
    #expect(events(context) == "ctx,close,mic off")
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

  @Test("rapid back-to-back dictation presses tag packets by session token and clean up interrupted sessions")
  func rapidBackToBackDictationAndTokens() throws {
    let context = try capture(started: false)
    context.evaluateScript(
      """
      navigator.audioSession = {type: "auto"};
      window.preloadCues("start", "stop");
      """
    )
    for token in 1...5 {
      context.evaluateScript("window.begin(\(token))")
      context.evaluateScript("fireAudio(256)")
      #expect(context.evaluateScript("messages[messages.length - 1].token")?.toInt32() == Int32(token))
      // Finish with stop cue, then immediately begin the next session before the stop chime drains.
      context.evaluateScript("window.finish(true)")
      if token == 5 {
        context.evaluateScript("player.onended()")
        context.evaluateScript("timers[200]()")
      }
    }
    #expect(context.exception == nil)
    #expect(context.evaluateScript("messages.map(m => m.token).join(',')")?.toString() == "1,2,3,4,5")
    #expect(context.evaluateScript("navigator.audioSession.type")?.toString() == "auto")
    #expect(context.evaluateScript("window.hasActiveCapture()")?.toBool() == false)

    // Rapid cancel during pending getUserMedia followed immediately by a new press never leaks or clobbers the new one.
    context.evaluateScript(
      """
      let resolvers = [];
      let stoppedStreams = 0;
      const makeStream = id => {
        const t = {muted: false, enabled: true, stop() { stoppedStreams++; events.push("stop:" + id); }};
        return {getTracks: () => [t], getAudioTracks: () => [t]};
      };
      navigator.mediaDevices.getUserMedia = () => new Promise(resolve => resolvers.push(resolve));
      window.begin(10);
      window.finish();
      window.begin(11);
      resolvers[0](makeStream(10));
      resolvers[1](makeStream(11));
      """
    )
    context.evaluateScript("fireAudio(256)")
    #expect(context.evaluateScript("stoppedStreams")?.toInt32() == 1)
    #expect(context.evaluateScript("messages[messages.length - 1].token")?.toInt32() == 11)
    #expect(context.evaluateScript("navigator.audioSession.type")?.toString() == "play-and-record")
    context.evaluateScript("window.finish()")
    #expect(context.evaluateScript("stoppedStreams")?.toInt32() == 2)
    #expect(context.evaluateScript("navigator.audioSession.type")?.toString() == "auto")
  }

  @Test("window.finish awaits AudioContext.close before resolving and bounds a stalled close")
  func finishAwaitsAudioContextClose() throws {
    let context = try capture(started: false)
    context.evaluateScript(
      """
      let resolveClose, finished = false;
      navigator.audioSession = {type: "auto"};
      function beginPendingClose(hanging) {
        finished = false;
        AudioContext.prototype.close = function() {
          events.push("close");
          return new Promise(resolve => { if (!hanging) resolveClose = resolve; });
        };
        window.begin();
      }
      beginPendingClose(false);
      """
    )
    context.evaluateScript("window.finish().then(() => { finished = true; })")
    #expect(context.evaluateScript("finished")?.toBool() == false)
    // audioSession.type resets before AudioContext.close() starts so WebKit deactivates on close.
    #expect(context.evaluateScript("navigator.audioSession.type")?.toString() == "auto")
    context.evaluateScript("resolveClose()")
    #expect(context.evaluateScript("finished")?.toBool() == true)
    #expect(context.evaluateScript("navigator.audioSession.type")?.toString() == "auto")

    // A never-resolving close settles on its 500ms ceiling so native deactivation still runs.
    context.evaluateScript("beginPendingClose(true)")
    context.evaluateScript("window.finish().then(() => { finished = true; })")
    #expect(context.evaluateScript("finished")?.toBool() == false)
    #expect(context.evaluateScript("navigator.audioSession.type")?.toString() == "auto")
    context.evaluateScript("timers[500]()")
    #expect(context.evaluateScript("finished")?.toBool() == true)
    #expect(context.evaluateScript("navigator.audioSession.type")?.toString() == "auto")
  }
}
