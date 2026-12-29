/// A local document with no network, external scripts or storage. The only
/// outgoing messages are mono PCM, the meter value and a failure signal.
///
/// Loading the page leaves the microphone and audio context untouched until
/// `window.begin` is explicitly invoked after a mic tap.
enum KeyboardCapturePage {
  static let host = "capture.blurt.invalid"
  static let validPacketByteCounts: Set<Int> = [512, 1_536]
  private static let header = """
    <!doctype html>
    <meta http-equiv="Content-Security-Policy"
      content="default-src 'none'; script-src 'unsafe-inline'; base-uri 'none'; form-action 'none'">
    """

  static let html = """
    \(header)
    <script>
    \(wakeLock)
    (() => {
      const send = value => window.webkit.messageHandlers.capture.postMessage(value);
      const firstSamples = 256, steadySamples = 768;
      const pcmBuffer = new ArrayBuffer(steadySamples * 2);
      const pcmSamples = new Int16Array(pcmBuffer);
      const pcmBytes = new Uint8Array(pcmBuffer);
      const cueBytes = new Map();
      let preloaded = {start: null, stop: null};
      let current = null, closing = null;
      window.hasActiveCapture = () => Boolean(current && !current.stopped);

      function decodeBytes(data) {
        let bytes = cueBytes.get(data);
        if (!bytes) {
          const raw = atob(data);
          bytes = new Uint8Array(raw.length);
          for (let i = 0; i < raw.length; i++) bytes[i] = raw.charCodeAt(i);
          cueBytes.set(data, bytes);
        }
        return bytes.slice().buffer;
      }

      window.preloadCues = (startCue, stopCue) => {
        preloaded = {start: startCue || null, stop: stopCue || null};
        if (preloaded.start) decodeBytes(preloaded.start);
        if (preloaded.stop) decodeBytes(preloaded.stop);
      };

      function encodeBase64(bytes) {
        let raw = "";
        for (let i = 0; i < bytes.length; i++) raw += String.fromCharCode(bytes[i]);
        return btoa(raw);
      }

      function playBuffer(graph, buffer) {
        const player = graph.createBufferSource();
        player.buffer = buffer;
        const gain = graph.createGain();
        gain.gain.value = 0.35;
        player.connect(gain).connect(graph.destination);
        return new Promise(resolve => {
          player.onended = resolve;
          player.start();
        });
      }

      function flushPCM(session, samples, count) {
        let energy = 0;
        for (let i = 0; i < count; i++) {
          const v = Math.max(-1, Math.min(1, Number.isFinite(samples[i]) ? samples[i] : 0));
          pcmSamples[i] = Math.round(v * (v < 0 ? 32768 : 32767));
          energy += v * v;
        }
        const level = Math.min(1, Math.sqrt(energy / count) * 8) || 0;
        const bytes = count === steadySamples ? pcmBytes : pcmBytes.subarray(0, count * 2);
        send({token: session.token, pcm: encodeBase64(bytes), level});
      }

      \(sessionCleanup)

      function outputDrainMs(graph) {
        const latencyMs = Math.ceil(((graph?.baseLatency || 0) + (graph?.outputLatency || 0)) * 1000);
        return Math.min(450, Math.max(200, latencyMs + 120));
      }

      window.chime = async (data, finishing = false, session = current) => {
        if (!session || session.stopped !== finishing || session.closed || !session.graph) return;
        let buffer = null;
        if (finishing && session.stopBuffer) {
          buffer = await session.stopBuffer;
        } else if (typeof data === "string") {
          buffer = await session.graph.decodeAudioData(decodeBytes(data));
        }
        if (!buffer || session.stopped !== finishing || session.closed || !session.graph) return;
        await playBuffer(session.graph, buffer);
      };

      window.finish = async data => {
        const session = current;
        if (!session || session.stopped) return;
        session.stopped = true;
        window.allowSleep();
        if (session.tap) {
          session.tap.onaudioprocess = null;
          session.tap.disconnect();
          session.tap = null;
        }
        const tracks = session.stream ? session.stream.getTracks() : [];
        session.tracks = tracks;
        if (!session.graph || !data) {
          await closeSession(session);
          return;
        }
        // Stopping the track switches the iPhone audio route mid-chime.
        // Disable input now and release the muted track after output drains.
        tracks.forEach(track => track.enabled = false);
        closing = session;
        // A stalled decode, ended event or output drain must not leave the
        // audio graph or the native caller's awaited finish alive indefinitely.
        const deadline = new Promise(resolve => {
          session.releaseWait = resolve;
          session.releaseTimer = setTimeout(resolve, 1000);
        });
        const playAndDrain = async () => {
          await window.chime(data, true, session);
          // Web Audio's ended event precedes the hardware/Bluetooth output buffer.
          if (!session.closed) {
            const drain = outputDrainMs(session.graph);
            await new Promise(resolve => setTimeout(resolve, drain));
          }
        };
        try {
          await Promise.race([playAndDrain(), deadline]);
        } finally {
          if (closing === session) closing = null;
          await closeSession(session);
        }
      };

      function fail(session) {
        if (session === current && !session.stopped) {
          window.finish();
          send({token: session.token, failed: true});
        }
      }
      window.begin = async (startCue, stopCue, token = 0) => {
        if (closing) {
          const prev = closing;
          closing = null;
          closeSession(prev);
        }
        if (current && !current.stopped) window.finish();
        const session = {
          token, stream: null, graph: null, tap: null, tracks: [], stopBuffer: null,
          stopped: false, closed: false, started: false, releaseTimer: null, releaseWait: null
        };
        current = session;
        try {
          // Request the screen wake lock synchronously inside callAsyncJavaScript's
          // transient user activation so WebKit grants ScreenWakeLock on iOS.
          window.keepAwake();
          if (navigator.audioSession) navigator.audioSession.type = "play-and-record";
          // Leave WebKit's voice processing on. Raw input can be too quiet
          // for the live preview to hear, though the final text is complete.
          const streamPromise = navigator.mediaDevices.getUserMedia({audio: {channelCount: 1}, video: false});
          streamPromise.then(s => {
            if (session.stopped || session.closed) {
              s.getTracks().forEach(track => track.stop());
              resetAudioSession();
            }
          }).catch(() => {});
          const graph = new AudioContext({sampleRate: 16000});
          session.graph = graph;
          if (graph.sampleRate !== 16000) throw Error();
          const startData = startCue !== undefined ? startCue : preloaded.start;
          const stopData = stopCue !== undefined ? stopCue : preloaded.stop;
          const startBuffer = startData
            ? graph.decodeAudioData(decodeBytes(startData)).catch(() => null)
            : null;
          session.stopBuffer = stopData
            ? graph.decodeAudioData(decodeBytes(stopData)).catch(() => null)
            : null;
          const stream = await streamPromise;
          if (session.stopped || session.closed) return;
          session.stream = stream;
          const track = stream.getAudioTracks()[0];
          track.onended = () => fail(session);
          const source = graph.createMediaStreamSource(stream);
          const tap = graph.createScriptProcessor(firstSamples, 1, 1);
          session.tap = tap;
          const batch = new Float32Array(steadySamples);
          let buffered = 0;
          tap.onaudioprocess = event => {
            if (session.stopped || track.muted) return;
            const input = event.inputBuffer.getChannelData(0);
            if (!session.started) {
              session.started = true;
              window.keepAwake();
              if (startBuffer) {
                startBuffer.then(buffer => {
                  if (buffer && !session.stopped && !session.closed && session.graph) {
                    playBuffer(session.graph, buffer).catch(() => {});
                  }
                });
              }
              flushPCM(session, input, input.length);
              return;
            }
            if (buffered + input.length > steadySamples) {
              if (buffered > 0) { flushPCM(session, batch, buffered); buffered = 0; }
              flushPCM(session, input, input.length);
              return;
            }
            batch.set(input, buffered);
            buffered += input.length;
            if (buffered >= steadySamples) {
              flushPCM(session, batch, buffered);
              buffered = 0;
            }
          };
          source.connect(tap);
          // The tap's output stays silent. Only the chime goes to the speaker.
          tap.connect(graph.destination);
          await graph.resume();
        } catch {
          fail(session);
        }
      };
    })();
    </script>
    """
}

extension KeyboardCapturePage {
  private static let sessionCleanup = """
    function resetAudioSession() {
      if (navigator.audioSession && !window.hasActiveCapture()) {
        navigator.audioSession.type = "auto";
      }
    }

    function closeSession(session) {
      if (!session || session.closed) return Promise.resolve();
      session.closed = true;
      clearTimeout(session.releaseTimer);
      session.releaseWait?.();
      session.releaseWait = null;
      session.tracks.forEach(track => track.stop());
      session.tracks = [];
      if (session.graph) {
        const graph = session.graph;
        session.graph = null;
        let settled = false;
        return new Promise(resolve => {
          const done = () => {
            if (settled) return;
            settled = true;
            clearTimeout(timer);
            resetAudioSession();
            resolve();
          };
          const timer = setTimeout(done, 500);
          Promise.resolve(graph.close()).catch(() => {}).finally(done);
        });
      }
      resetAudioSession();
      return Promise.resolve();
    }
    """

  // The keyboard can be in another app, where Blurt's own idle timer has
  // no effect. Request a screen wake lock synchronously in window.begin (while
  // callAsyncJavaScript carries transient user activation) and keep it until stop.
  private static let wakeLock = """
    (() => {
      let lock, retry, requesting = false, active = false, epoch = 0;
      // WebKit can release a lock while the keyboard is temporarily obscured.
      // A granted lock is valid only until its release event.
      async function acquire(token) {
        if (!active || token !== epoch || document.hidden || requesting || (lock && !lock.released)) return;
        requesting = true;
        try {
          const granted = await navigator.wakeLock.request("screen");
          if (!active || token !== epoch) return await granted.release();
          lock = granted;
          granted.onrelease = () => {
            if (!active || token !== epoch || lock !== granted) return;
            lock = null;
            if (!document.hidden) retry = setTimeout(() => acquire(token), 1000);
          };
        } catch {
          // A power policy can deny the request. Recording continues.
        } finally {
          requesting = false;
          // A new recording may have started while this request was pending.
          if (active && token !== epoch) acquire(epoch);
        }
      }
      let onVisibility = null;
      window.keepAwake = async () => {
        if (active || !navigator.wakeLock || !window.hasActiveCapture?.()) return;
        active = true;
        const token = ++epoch;
        onVisibility = () => acquire(token);
        document.addEventListener("visibilitychange", onVisibility);
        await acquire(token);
      };
      window.allowSleep = () => {
        epoch++;
        if (!active) return;
        active = false;
        if (onVisibility) {
          document.removeEventListener("visibilitychange", onVisibility);
          onVisibility = null;
        }
        clearTimeout(retry);
        const held = lock;
        lock = null;
        held?.release().catch(() => {});
      };
    })();
    """
}
