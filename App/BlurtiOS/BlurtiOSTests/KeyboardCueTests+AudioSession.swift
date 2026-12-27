import JavaScriptCore
import Testing

extension KeyboardCueTests {
  @Test("preloaded cues work with zero-argument begin and finish(true), and capture disables WebRTC DSP")
  func preloadedCuesAndDisabledDSP() throws {
    let context = try capture(started: false)
    context.evaluateScript("window.preloadCues('start', 'stop'); window.begin()")
    #expect(events(context) == "gum,ctx,tap:256")
    let dspDisabled = context.evaluateScript(
      """
      lastConstraints.audio.channelCount === 1
        && lastConstraints.audio.echoCancellation === false
        && lastConstraints.audio.noiseSuppression === false
        && lastConstraints.audio.autoGainControl === false
      """
    )
    #expect(dspDisabled?.toBool() == true)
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
}
