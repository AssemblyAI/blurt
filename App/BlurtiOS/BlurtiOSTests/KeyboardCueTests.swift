import Foundation
import JavaScriptCore
import Testing

/// Exercise the keyboard's actual script with an inert mic and a player
/// whose end event we control. No audio permission, speaker or network.
@MainActor
struct KeyboardCueTests {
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

  private func events(_ context: JSContext) -> String? {
    context.evaluateScript("events.join(',')")?.toString()
  }

  private func capture() throws -> JSContext {
    let context = try #require(JSContext())
    context.evaluateScript(
      """
      const window = this, events = [], atob = value => value;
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
