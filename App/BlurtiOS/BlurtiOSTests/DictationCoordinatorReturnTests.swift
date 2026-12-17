import BlurtEngine
import Foundation
import Testing
import UIKit

@testable import BlurtiOS
@testable import BlurtiOSCore

/// The way back after the keyboard's hop: when the coordinator asks iOS for
/// the host app, and when it does not (`HopReturn`, `HostReturn`).
@Suite("Dictation coordinator: the hop's return", .serialized)
@MainActor
struct DictationCoordinatorReturnTests {
  final class Returns {
    var hosts: [String] = []
  }

  struct Bench {
    let coordinator: DictationCoordinator
    let rig: WindowRig
    let returns: Returns
  }

  static let messages = "com.apple.MobileSMS"

  /// This test's own App Group: a fresh scratch suite each test, since
  /// Swift Testing runs every test on a new instance of the suite.
  let store = SharedStore.scratch()

  /// A coordinator that believes the app is in `state` when a URL lands, and
  /// records every host it asks iOS for.
  func make(state: UIApplication.State = .background, acceptsReturn: Bool = true) -> Bench {
    let rig = WindowRig(store: store)
    let returns = Returns()
    let coordinator = DictationCoordinator(
      window: rig.window,
      defaults: freshDefaults(),
      apiKey: APIKeyModel(keyStore: InMemoryAPIKeyStore()) { _ in .unreachable },
      transcriber: StubTranscriber(text: "hello"),
      clock: rig.clock,
      appState: { state },
      hostReturner: { host in
        returns.hosts.append(host)
        return acceptsReturn
      }
    )
    coordinator.start()
    return Bench(coordinator: coordinator, rig: rig, returns: returns)
  }

  @Test("keyboard consent alone keeps the microphone session closed")
  func keyboardConsentOnly() {
    let coordinator = make(state: .active).coordinator
    coordinator.defaults.removeObject(forKey: AIConsent.defaultsKey)
    coordinator.grantKeyboardConsent()
    #expect(AIConsent.isGranted(in: coordinator.defaults))
    #expect(!coordinator.window.isOn)
    #expect(!coordinator.needsConsent)
  }

  /// A hop from Messages, handled with `expectsKeeper` set, and the window
  /// then open: the point at which the return is decided.
  func hopped(expectsKeeper: Bool) async -> Bench {
    let bench = make()
    bench.coordinator.expectsKeeper = expectsKeeper
    bench.coordinator.handle(store.keyboardStartURL(reason: .sessionOff, host: Self.messages))
    await bench.rig.opened()
    return bench
  }

  @Test("a hop from another app goes back to it as soon as the window is open under a held mic")
  func returnsWhenOpen() async {
    let bench = make()
    let coordinator = bench.coordinator
    coordinator.handle(store.keyboardStartURL(reason: .sessionOff, host: Self.messages))
    #expect(coordinator.returnHost == Self.messages)
    #expect(coordinator.startedFromKeyboard)
    #expect(bench.returns.hosts.isEmpty, "not before the window is open")
    await bench.rig.opened()
    #expect(bench.returns.hosts == [Self.messages])
    #expect(coordinator.returnHost == nil && coordinator.returnCap == nil)
    #expect(!coordinator.startedFromKeyboard, "the hint is moot once the app has gone back")
    // The window's later records ask nothing more.
    await bench.rig.dictating()
    #expect(bench.returns.hosts == [Self.messages])
  }

  @Test("no return when the hop came with no host, from Blurt's own box, or with the app already in front")
  func noReturn() async {
    let bench = make()
    bench.coordinator.handle(store.keyboardStartURL(reason: .sessionOff, host: nil))
    #expect(bench.coordinator.returnHost == nil)
    bench.coordinator.handle(
      store.keyboardStartURL(reason: .sessionOff, host: Bundle.main.bundleIdentifier ?? "blurt")
    )
    #expect(bench.coordinator.returnHost == nil)
    await bench.rig.opened()
    #expect(bench.returns.hosts.isEmpty)

    let second = make(state: .active)
    let (active, activeRig, activeReturns) = (second.coordinator, second.rig, second.returns)
    active.handle(BlurtShared.startURL(reason: .sessionOff, host: Self.messages))
    #expect(active.returnHost == nil && !active.startedFromKeyboard)
    await activeRig.opened()
    #expect(activeReturns.hosts.isEmpty)
  }

  @Test("a verified keyboard launch can arrive after activation and offers a link if iOS refuses")
  func manualReturn() async {
    let bench = make(state: .active, acceptsReturn: false)
    let host = "com.apple.mobilenotes"
    bench.coordinator.handle(store.keyboardStartURL(reason: .sessionOff, host: host))
    #expect(bench.coordinator.manualReturnHost == nil)
    await bench.rig.opened()
    #expect(bench.returns.hosts == [host])
    #expect(bench.coordinator.manualReturnHost == host)
    #expect(bench.coordinator.startedFromKeyboard)
    await bench.rig.dictating()
    #expect(bench.returns.hosts == [host])
    bench.coordinator.sceneLeft()
    #expect(bench.coordinator.manualReturnHost == nil)
  }

  @Test("an external start URL cannot pick a return app")
  func externalStart() async {
    let bench = make()
    bench.coordinator.handle(BlurtShared.startURL(reason: .sessionOff, host: Self.messages))
    await bench.rig.opened()
    #expect(bench.returns.hosts.isEmpty)
    #expect(bench.coordinator.manualReturnHost == nil)
  }

  @Test("a keyboard request is short-lived, consumed once and bound to its destination")
  func keyboardHop() {
    let now = Date()
    func request() -> URL {
      store.keyboardStartURL(reason: .sessionOff, host: Self.messages, now: now)
    }
    let link = request()
    #expect(store.takeKeyboardHop(link, now: now))
    #expect(!store.takeKeyboardHop(link, now: now))
    #expect(!store.takeKeyboardHop(request(), now: now.addingTimeInterval(11)))
    #expect(!store.takeKeyboardHop(request(), now: now.addingTimeInterval(-1)))
    _ = request()
    let changed = BlurtShared.startURL(reason: .sessionOff, host: "com.apple.reminders")
    #expect(!store.takeKeyboardHop(changed, now: now))
  }

  @Test("return links are launch-only and never open a blank message")
  func destinations() {
    #expect(ReturnDestination(host: Self.messages).url == nil)
    #expect(ReturnDestination(host: "com.apple.MobileNotes").url?.absoluteString == "mobilenotes://")
    #expect(ReturnDestination(host: "com.apple.reminders").url?.scheme == "x-apple-reminderkit")
    #expect(ReturnDestination(host: "com.apple.mobilenotes.evil").url == nil)
    #expect(ReturnDestination(host: "https://example.org").url == nil)
  }

  @Test("with a keeper expected, the return waits for the keeper's report")
  func waitsForKeeper() async {
    let bench = await hopped(expectsKeeper: true)
    #expect(bench.returns.hosts.isEmpty, "open, but the keeper is not up")
    #expect(bench.coordinator.returnCap != nil, "the cap is armed")
    bench.rig.idle.report?(.idleChanged(.pip), bench.rig.idle.generation)
    #expect(await until { bench.returns.hosts == [Self.messages] })
    #expect(bench.coordinator.returnCap == nil, "the cap stands down")
  }

  @Test("with a keeper expected but silent, the return comes at the cap")
  func returnsAtCap() async {
    let bench = await hopped(expectsKeeper: true)
    #expect(bench.returns.hosts.isEmpty)
    // The cap is a task: advance only once it has parked on the clock, or the
    // advance lands first and the sleeper it meant to wake waits forever.
    #expect(await parked(on: bench.rig.clock, for: .seconds(BlurtShared.hopReturnCap)))
    bench.rig.clock.advance(by: .seconds(BlurtShared.hopReturnCap))
    #expect(await until { bench.returns.hosts == [Self.messages] })
    #expect(bench.coordinator.returnHost == nil)
  }

  @Test("the user leaving first, or the window closing before it opened, cancels the return")
  func cancelled() async {
    let cap = Duration.seconds(BlurtShared.hopReturnCap)
    let bench = await hopped(expectsKeeper: true)
    let coordinator = bench.coordinator
    // The cap parked first, so its going is the cancel's doing.
    #expect(await parked(on: bench.rig.clock, for: cap))
    coordinator.sceneLeft()
    #expect(coordinator.returnHost == nil && coordinator.returnCap == nil && !coordinator.startedFromKeyboard)
    #expect(!bench.rig.clock.sleepingFor.contains(cap), "the cap is off the clock")
    bench.rig.clock.advance(by: cap)
    #expect(bench.returns.hosts.isEmpty)

    // A window seen and then closed: the open did not hold.
    let later = await hopped(expectsKeeper: true)
    #expect(await parked(on: later.rig.clock, for: cap))
    await later.rig.closed()
    #expect(later.coordinator.returnHost == nil)
    #expect(!later.rig.clock.sleepingFor.contains(cap), "the cap is off the clock")
    later.rig.clock.advance(by: cap)
    #expect(later.returns.hosts.isEmpty)
  }

  @Test("declining consent clears the pending hop return so a later open does not jump back")
  func decliningConsentClearsReturn() async {
    let bench = make()
    let coordinator = bench.coordinator
    coordinator.apiKey.save("key")
    coordinator.handle(store.keyboardStartURL(reason: .sessionOff, host: Self.messages))
    #expect(coordinator.returnHost == Self.messages)
    #expect(coordinator.startedFromKeyboard)
    #expect(await until { coordinator.needsConsent })
    #expect(coordinator.returnHost == Self.messages && coordinator.startedFromKeyboard)

    coordinator.declineConsent()
    #expect(!coordinator.needsConsent)
    #expect(coordinator.returnHost == nil && coordinator.returnCap == nil)
    #expect(!coordinator.startedFromKeyboard)

    await bench.rig.opened()
    #expect(bench.returns.hosts.isEmpty)
  }

  @Test("a rejected key stops the hop from opening the window or bouncing back to the host")
  func rejectedKeyStopsBounce() async {
    let bench = make()
    let coordinator = bench.coordinator
    AIConsent.grant(in: coordinator.defaults)
    coordinator.apiKey.save("revoked-key")
    coordinator.apiKey.rejectionRecorder()(CredentialFingerprint("revoked-key"))
    coordinator.handle(store.keyboardStartURL(reason: .noKey, host: Self.messages))
    await coordinator.startListening()
    #expect(coordinator.needsKey)
    #expect(!coordinator.window.isOn)
    #expect(bench.returns.hosts.isEmpty)
  }
}
