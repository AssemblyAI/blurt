import AVFoundation
import BlurtEngine
import Synchronization

/// One key's start/stop chimes: where its pack comes from, the decoded
/// players, and the load that keeps them current.
final class CuePair {
  /// A pre-rolled player can wait on Core Audio in both play() and dealloc.
  /// The Mac and simulator serialize both with decoding on the cue queue.
  /// A physical iPhone keeps playback synchronous with its audio session.
  nonisolated private final class CuePlayers: Sendable {
    #if os(macOS) || targetEnvironment(simulator)
      static let queue = DispatchQueue(label: HostIdentity.current.queueLabel("Cues"), qos: .userInitiated)
    #endif

    private let start: Cue?
    private let stop: Cue?

    init(pack: SoundPack) {
      start = pack.startFileName.flatMap(Cue.init(named:))
      stop = pack.stopFileName.flatMap(Cue.init(named:))
    }

    #if os(macOS) || targetEnvironment(simulator)
      /// Keeps a playing cue alive past its remaining audio + CoreAudio output
      /// drain so a route re-prime or pack switch never cuts off an in-flight
      /// stop chime. Idle players are released immediately.
      private static func releaseWhenFinished(_ cue: Cue?) {
        guard let cue else {
          return
        }
        let remaining: TimeInterval? = cue.player.withLock { sound in
          guard let sound, sound.isPlaying else {
            sound = nil
            return nil
          }
          return max(0, sound.duration - sound.currentTime) + 0.15
        }
        guard let remaining else {
          return
        }
        Self.queue.asyncAfter(deadline: .now() + remaining) {
          cue.player.withLock { $0 = nil }
        }
      }
    #endif

    func play(_ edge: RecordingEdge) {
      #if os(macOS) || targetEnvironment(simulator)
        // Don't play a waiting chime after its pack or route has changed.
        Self.queue.async { [weak self] in self?.playFromStart(edge) }
      #else
        playFromStart(edge)
      #endif
    }

    private func playFromStart(_ edge: RecordingEdge) {
      let cue = edge == .began ? start : stop
      cue?.player.withLock { sound in
        sound?.currentTime = 0
        sound?.play()
      }
    }

    #if os(macOS) || targetEnvironment(simulator)
      deinit {
        // Explicitly empty the slots here. Dropping a captured reference on
        // the queue alone wouldn't guarantee it was the last reference.
        Self.queue.async { [start, stop] in
          Self.releaseWhenFinished(start)
          Self.releaseWhenFinished(stop)
        }
      }
    #endif
  }

  nonisolated private final class Cue: Sendable {
    let player: Mutex<AVAudioPlayer?>

    init?(named name: String) {
      guard let url = Bundle.main.url(forResource: name, withExtension: "m4a"),
        let sound = try? AVAudioPlayer(contentsOf: url)
      else {
        return nil
      }
      sound.volume = cueVolume
      #if os(macOS)
        // On iOS, activate audio only when playing the preview.
        sound.prepareToPlay()
      #endif
      player = Mutex(sound)
    }
  }

  /// The beat between a preview's start and stop chimes.
  private static let previewGap = Duration.milliseconds(380)

  /// The cues are deliberate UI accents, not music — they are normalized to a
  /// hot peak, so play them well below full scale so they read as a soft chime
  /// rather than blasting at the system output level.
  nonisolated private static let cueVolume: Float = 0.35

  /// Reads the key's current pack — re-read on every load, so a changed voice
  /// or action is picked up without rebuilding the pair.
  private let currentPack: () -> SoundPack
  private var players: CuePlayers?
  /// The pack the current players were decoded from, so a repeat load can skip
  /// re-decoding when nothing changed. `nil` until the first load.
  private var loaded: SoundPack?
  /// Monotonic ticket for in-flight decodes: only the newest one installs its
  /// players. This is the staleness check, **not** `loaded` equality — which
  /// cannot discriminate two loads of the *same* pack, and a route change forces
  /// exactly that. Without it, a decode already in flight when the route changed
  /// could land after the re-prime and install players primed against the old
  /// output route — the stall the re-prime exists to prevent.
  private var generation = 0

  init(currentPack: @escaping () -> SoundPack) {
    self.currentPack = currentPack
  }

  /// Loading the AAC and priming its audio queue both run off the main actor.
  @concurrent
  nonisolated private static func decode(_ pack: SoundPack) async -> CuePlayers {
    #if os(macOS) || targetEnvironment(simulator)
      await withCheckedContinuation { continuation in
        CuePlayers.queue.async { continuation.resume(returning: CuePlayers(pack: pack)) }
      }
    #else
      CuePlayers(pack: pack)
    #endif
  }

  /// Decodes and installs the players for the current selection if they aren't
  /// already loaded. The decode itself hops off the main actor. Returns once
  /// the players are assigned. `force` skips the already-loaded short-circuit,
  /// for a re-prime where the selection is unchanged and only the output route
  /// moved.
  func load(force: Bool = false) async {
    let pack = currentPack()
    guard force || pack != loaded else {
      return
    }
    generation += 1
    let ticket = generation
    // A second preview can arrive before the first decode returns. Don't
    // let it mistake the previous players for a cache hit on the new pack.
    loaded = nil
    let decoded = await Self.decode(pack)
    // Re-check after the off-actor decode: whoever asked last owns the players.
    // Both are written synchronously above (no await between read and write), so
    // exactly one in-flight decode passes this guard — the newest. Ticketed
    // rather than compared against `loaded`, so two loads of the same pack (a
    // rapid pack switch back, or any forced route re-prime) can still tell
    // each other apart.
    guard ticket == generation else {
      return
    }
    players = decoded
    loaded = pack
  }

  /// Reloads for a newly selected pack and previews it (start, then stop a beat
  /// apart) so the choice is audible immediately — after the reload lands, so
  /// the preview uses the freshly decoded players. Silent for `.none` (both
  /// players are nil).
  func preview() async {
    await load()
    guard !Task.isCancelled, loaded == currentPack() else {
      return
    }
    let ticket = generation
    playStart()
    try? await Task.sleep(for: Self.previewGap)
    guard !Task.isCancelled, ticket == generation else {
      return
    }
    playStop()
  }

  func playStart() { players?.play(.began) }
  func playStop() { players?.play(.ended) }
}
