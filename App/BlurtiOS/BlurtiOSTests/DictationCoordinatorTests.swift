import BlurtEngine
import Foundation
import Testing

@testable import BlurtiOS
@testable import BlurtiOSCore

/// The coordinator over a faked window and an in-memory key: what a launch
/// writes, and how a command is answered without the session hearing of it.
/// The router's rows are `CommandRouterTests`; this is the ack path around it.
/// A press the session does take, and what follows it, is
/// `DictationCoordinatorTests+Dictation.swift`.
@Suite("Dictation coordinator", .serialized)
@MainActor
struct DictationCoordinatorTests {
  /// The words every stub transcript carries.
  static let transcript = "hello there"

  /// This test's own App Group: a fresh scratch suite each test, since
  /// Swift Testing runs every test on a new instance of the suite.
  let store = SharedStore.scratch()

  /// The instant the coordinator judges the keyboard's presence at, held for
  /// the whole test, and the one `onScreen` dates its presence from: a
  /// keyboard "seen 11 s ago" stays 11 s old however slowly the run goes
  /// (ASan has taken a minute), never crossing `presenceWindow` mid-test.
  let frozenNow = Date()

  /// A coordinator over a rig's window, transcribing offline and ticking on
  /// the rig's clock. `holdsStart` holds a press's start until the test calls
  /// `rig.source.releaseStart()`, so `.connecting` can be seen; `holdsClose`
  /// holds the source's close until `rig.source.releaseClose()`, so a press can
  /// land while the window is closing.
  func coordinator(holdsStart: Bool = false, holdsClose: Bool = false) -> (DictationCoordinator, WindowRig) {
    let rig = WindowRig(store: store, holdsClose: holdsClose, holdsStart: holdsStart)
    let frozen = frozenNow
    let heldNow: @Sendable () -> Date = { frozen }
    // Simulated recordings should never open the host's audio device for a chime.
    let defaults = freshDefaults()
    SoundPackStore(catalog: .blurt, defaults: defaults).soundPack = .silent
    let coordinator = DictationCoordinator(
      window: rig.window,
      defaults: defaults,
      apiKey: APIKeyModel(keyStore: InMemoryAPIKeyStore()) { _ in .unreachable },
      transcriber: StubTranscriber(text: Self.transcript),
      clock: rig.clock,
      now: heldNow
    )
    return (coordinator, rig)
  }

  func command(
    _ kind: KeyboardCommand.Kind,
    id: UUID = UUID(),
    keyboard: String = "kb-1",
    controllerID: String? = nil,
    documentID: UUID? = nil,
    isSecure: Bool? = nil  // swiftlint:disable:this discouraged_optional_boolean
  ) -> KeyboardCommand {
    KeyboardCommand(
      id: id,
      kind: kind,
      priorText: isSecure == true ? nil : "Hi",
      selectedText: nil,
      sentAt: Date(),
      keyboard: keyboard,
      controllerID: controllerID,
      documentID: documentID,
      isSecure: isSecure
    )
  }

  /// Writes the command where the keyboard would and lets the coordinator take it.
  func send(_ command: KeyboardCommand, to coordinator: DictationCoordinator) {
    store.write(command, forKey: BlurtShared.Key.command)
    coordinator.handleCommand()
  }

  @Test("start writes a fresh launch: no window, sequence 0, and the phase idle under it")
  func start() {
    store.listeningState = ListeningState(launchID: UUID(), sequence: 9, window: .open, micLive: true)
    let (coordinator, rig) = coordinator()
    coordinator.start()
    let record = store.listeningState
    #expect(record?.window == .closed)
    #expect(record?.sequence == 0)
    #expect(record?.launchID == rig.window.launchID)
    #expect(record?.reason == .sessionOff)
    #expect(rig.state == record, "the window's own, so its beats renew it")
    #expect(!store.isListening)
    let phase = store.read(PhaseSnapshot.self, forKey: BlurtShared.Key.phase)
    #expect(phase?.state == .idle)
    #expect(phase?.launchID == rig.window.launchID)
    #expect(phase?.dictation == nil && phase?.answers == nil)
  }

  @Test(
    "a press to a closed window is acked notListening and never submitted; its resend is answered the same")
  func pressToClosedWindow() async {
    let (coordinator, rig) = coordinator()
    coordinator.start()
    let press = command(.press)
    send(press, to: coordinator)
    let ack = store.commandAck
    #expect(ack?.commandID == press.id)
    #expect(ack?.outcome == .notListening(.sessionOff))
    #expect(ack?.launchID == rig.window.launchID)
    #expect(store.read(KeyboardCommand.self, forKey: BlurtShared.Key.command) == nil, "consumed")
    #expect(coordinator.inFlight == nil)
    #expect(coordinator.answers == nil)
    #expect(coordinator.lastCommandID == nil)
    try? await Task.sleep(for: .milliseconds(200))  // wall-clock-ok: absence check: a slow runner can only make it pass
    #expect(coordinator.phase == .idle, "nothing reached the session")
    #expect(rig.source.started == 0)
    // The same press again — a missed ack — gets the same answer and nothing more.
    store.commandAck = nil
    send(press, to: coordinator)
    #expect(store.commandAck?.outcome == .notListening(.sessionOff))
    #expect(coordinator.answered.count == 1)
  }

  @Test(
    "a press while the window is closing is refused on the window as it is, never promised the mic on its way out")
  func pressWhileClosing() async {
    let (coordinator, rig) = coordinator(holdsClose: true)
    coordinator.start()
    coordinator.apiKey.save("key")
    #expect(await rig.opened())
    rig.window.close()
    #expect(await until { rig.source.isClosing && rig.window.liveState.window == .closing })
    let press = command(.press)
    send(press, to: coordinator)
    #expect(store.commandAck?.commandID == press.id)
    #expect(store.commandAck?.outcome == .notListening(.sessionOff))
    #expect(coordinator.inFlight == nil && coordinator.answers == nil)
    #expect(rig.source.started == 0, "nothing submitted")
    rig.source.releaseClose()
    #expect(await until { rig.state?.window == .closed })
    #expect(coordinator.phase == .idle)
  }

  @Test("a release or cancel with nothing in flight is acked nothingInFlight")
  func endingNothing() {
    let (coordinator, _) = coordinator()
    coordinator.start()
    let release = command(.release)
    send(release, to: coordinator)
    #expect(store.commandAck?.outcome == .nothingInFlight)
    let cancel = command(.cancel)
    send(cancel, to: coordinator)
    #expect(store.commandAck?.commandID == cancel.id)
    #expect(store.commandAck?.outcome == .nothingInFlight)
    #expect(coordinator.lastCommandID == nil)
  }

  @Test(
    "the answered ids are bounded: the oldest make room, and a resend of one of those is decided afresh")
  func answeredBounded() {
    let (coordinator, _) = coordinator()
    coordinator.start()
    let first = command(.press)
    send(first, to: coordinator)
    for _ in 0..<DictationCoordinator.answeredCapacity { send(command(.press), to: coordinator) }
    #expect(coordinator.answered.count == DictationCoordinator.answeredCapacity)
    #expect(coordinator.answered[first.id] == nil)
    // Decided afresh means answered from the record, which still says the session is off.
    send(first, to: coordinator)
    #expect(store.commandAck?.outcome == .notListening(.sessionOff))
    #expect(coordinator.answered.count == DictationCoordinator.answeredCapacity)
  }

  @Test("the setup hop sets the Full Access flag and opens no window; the start hop asks for one")
  func hops() async {
    let (coordinator, rig) = coordinator()
    coordinator.start()
    coordinator.handle(BlurtShared.setupURL(need: BlurtShared.fullAccessNeed))
    #expect(coordinator.needsFullAccess)
    try? await Task.sleep(for: .milliseconds(100))  // wall-clock-ok: absence check: a slow runner can only make it pass
    #expect(rig.source.opened == 0)
    #expect(rig.state?.window == .closed && rig.state?.sequence == 0, "the window published only its launch")
    #expect(store.listeningState?.window == .closed)
    SessionAutoStart.setTurnedOff(true, in: coordinator.defaults)
    coordinator.handle(BlurtShared.startURL(reason: .sessionOff))
    #expect(!SessionAutoStart.isTurnedOff(in: coordinator.defaults), "the keyboard's ask undoes an earlier off")
    // No key in the in-memory store: the hop stops at the key, with no window.
    #expect(await until { coordinator.needsKey })
    #expect(rig.source.opened == 0)
  }

  @Test("the watchdog's tick keeps a dead keyboard's dictation inside the row: released within the watchdog and a tick")
  func watchdogCadence() {
    #expect(DictationCoordinator.watchdogTick == .seconds(2))
    #expect(BlurtShared.ownerWatchdog + 2 <= 12)
    #expect(DictationCoordinator.watchdogTick < .seconds(SharedStore.keyboardHeartbeatInterval))
  }
}
