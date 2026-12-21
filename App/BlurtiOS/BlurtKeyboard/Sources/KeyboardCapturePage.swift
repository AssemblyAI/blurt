/// A local document with no network, external scripts or storage. The only
/// outgoing messages are mono PCM, the meter value and a failure signal.
enum KeyboardCapturePage {
  static let host = "capture.blurt.invalid"
  private static let header = """
    <!doctype html>
    <meta http-equiv="Content-Security-Policy"
      content="default-src 'none'; script-src 'unsafe-inline'; base-uri 'none'; form-action 'none'">
    """

  // The keyboard can be in another app, where Blurt's own idle timer has
  // no effect. Ask from the visible keyboard in either recording mode.
  private static let wakeLock = """
    (() => {
      let lock, stopped = false;
      window.keepAwake = async () => {
        if (stopped || !navigator.wakeLock) return;
        try {
          const granted = await navigator.wakeLock.request("screen");
          if (stopped) await granted.release();
          else lock = granted;
        } catch {
          // A power policy can deny the request. Recording continues.
        }
      };
      window.allowSleep = () => {
        if (stopped) return;
        stopped = true;
        lock?.release().catch(() => {});
      };
    })();
    """

  /// With an app-held mic this document has no capture code or message bridge.
  static let displayOnly = """
    \(header)
    <script>
    \(wakeLock)
    </script>
    """

  static let html = """
    \(header)
    <script>
    \(wakeLock)
    (() => {
      const send = value => window.webkit.messageHandlers.capture.postMessage(value);
      let stream, graph, tap, stopped = false;
      window.chime = async (data, finishing = false) => {
        if (stopped !== finishing) return;
        const bytes = Uint8Array.from(atob(data), c => c.charCodeAt(0));
        const buffer = await graph.decodeAudioData(bytes.buffer);
        if (stopped !== finishing) return;
        const player = graph.createBufferSource();
        player.buffer = buffer;
        const gain = graph.createGain();
        gain.gain.value = 0.35;
        player.connect(gain).connect(graph.destination);
        await new Promise(resolve => {
          player.onended = resolve;
          player.start();
        });
      };
      window.finish = async data => {
        if (stopped) return;
        stopped = true;
        window.allowSleep();
        if (tap) { tap.onaudioprocess = null; tap.disconnect(); }
        const tracks = stream ? stream.getTracks() : [];
        const release = () => tracks.forEach(track => track.stop());
        if (!graph || !data) {
          release();
          if (graph) await graph.close();
          return;
        }
        // Stopping the track switches the iPhone audio route mid-chime.
        // Disable input now and release the muted track after output drains.
        tracks.forEach(track => track.enabled = false);
        const timeout = setTimeout(release, 600);
        try {
          await window.chime(data, true);
          // Web Audio's ended event precedes the last speaker buffer.
          await new Promise(resolve => setTimeout(resolve, 80));
        } finally {
          clearTimeout(timeout);
          release();
          await graph.close();
        }
      };
      function fail() {
        if (!stopped) { window.finish(); send("failed"); }
      }
      async function begin() {
        if (navigator.audioSession) navigator.audioSession.type = "play-and-record";
        stream = await navigator.mediaDevices.getUserMedia({audio: {channelCount: 1}, video: false});
        if (stopped) { stream.getTracks().forEach(track => track.stop()); return; }
        const track = stream.getAudioTracks()[0];
        track.onended = fail;
        graph = new AudioContext({sampleRate: 16000});
        if (graph.sampleRate !== 16000) throw Error();
        const source = graph.createMediaStreamSource(stream);
        tap = graph.createScriptProcessor(1024, 1, 1);
        tap.onaudioprocess = event => {
          if (stopped || track.muted) return;
          const input = event.inputBuffer.getChannelData(0);
          const pcm = new DataView(new ArrayBuffer(input.length * 2));
          let energy = 0;
          for (let i = 0; i < input.length; i++) {
            const v = Math.max(-1, Math.min(1, input[i]));
            pcm.setInt16(i * 2, Math.round(v * (v < 0 ? 32768 : 32767)), true);
            energy += v * v;
          }
          const level = Math.min(1, Math.sqrt(energy / input.length) * 8);
          send({pcm: btoa(String.fromCharCode(...new Uint8Array(pcm.buffer))), level});
        };
        source.connect(tap);
        // The tap's output stays silent. Only the chime goes to the speaker.
        tap.connect(graph.destination);
        await graph.resume();
      }
      begin().catch(fail);
    })();
    </script>
    """
}
