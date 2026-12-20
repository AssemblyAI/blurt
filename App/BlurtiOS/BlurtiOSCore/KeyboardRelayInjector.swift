// mutate-not-target: Delivery uses Darwin notifications, shared defaults and the system pasteboard.
import BlurtEngine
import Foundation
import UIKit
import UniformTypeIdentifiers

/// The engine's paste seam on iPhone. Nothing here can type into another app;
/// only the keyboard can, so "insert" means hand the words to the keyboard
/// and ping it — then make sure they arrived. The keyboard takes the result
/// out of the App Group once it has inserted it; if it hasn't within a few
/// seconds (it was dismissed, suspended with its app, or killed), or if no
/// keyboard is on screen at all, the words go to the clipboard instead and
/// the pipeline shows its quiet "Copied" — the degradation the Mac uses when
/// nothing editable is focused — rather than a "Pasted" nobody saw.
///
/// The text goes over as returned: the keyboard applies
/// `InsertionSeparator.withLeadingSeparator` against the *live* text before the
/// cursor, which may have moved since the press.
package nonisolated struct KeyboardRelayInjector: InjectorProtocol {
  /// How long the keyboard gets to insert before the clipboard takes over.
  package static let deliveryTimeout: TimeInterval = 3
  package static let deliveryPoll: Duration = .milliseconds(250)
  /// A result not taken by then is signalled once more: a Darwin
  /// notification can be missed, and a second one costs nothing (DESIGN.md).
  package static let resignalAfter: TimeInterval = 1
  private static let log = HostIdentity.current.logger("Relay")

  /// How long a password field's words stay on the clipboard when no keyboard
  /// took them: the engine's `TargetSecurity.concealedClipboardLifetime`, the
  /// Mac's figure, as an iOS expiry.
  package static let secureClipboardLifetime = TimeInterval(
    TargetSecurity.concealedClipboardLifetime.components.seconds
  )

  /// The App Group the words are handed over through.
  package let store: SharedStore

  /// The field the words are for: the one that sent the accepted stop, else
  /// the one whose press started the dictation (`DictationCoordinator`). A nil
  /// keyboard means whichever keyboard is up.
  package var presser: @Sendable () -> ResultAddress = { ResultAddress() }

  /// The clock the delivery waits on: real time, or a test's, so the timeout
  /// and the re-signal are stepped through rather than waited out.
  package let clock: any Clock<Duration> & Sendable

  /// The time a keyboard's presence is judged against: the wall clock, or a
  /// test's fixed instant, so a slow run can't age the keyboard out from under
  /// the words before they are delivered.
  package let now: @Sendable () -> Date

  /// The pasteboard the words fall back to: the general one, or — named — a
  /// test's own, since the general one is the simulator's and every test
  /// running beside it could write to it.
  package let pasteboardName: String?

  /// The keyboard process on screen: the presence record's, or — for a
  /// keyboard build that writes none yet — the older heartbeat keys'.
  private var onScreen: String? {
    let instant = now()
    if let record = store.keyboardOnScreen(now: instant) {
      return record.processID
    }
    return store.isKeyboardPresent(now: instant) ? store.keyboardInstance : nil
  }

  package init(
    store: SharedStore,
    presser: @escaping @Sendable () -> ResultAddress = { ResultAddress() },
    clock: any Clock<Duration> & Sendable = ContinuousClock(),
    now: @escaping @Sendable () -> Date = { Date() },
    pasteboardName: String? = nil
  ) {
    self.store = store
    self.presser = presser
    self.clock = clock
    self.now = now
    self.pasteboardName = pasteboardName
  }

  package func setTarget(_: CapturedFocus?) {
    // Nothing to aim: the keyboard that asked is the target, read from `presser` at insert time.
  }

  /// Only `.secure` conceals here: the keyboard reads the field it is attached
  /// to and says whether it holds a password (`isPasswordField`), and iOS has
  /// no AX-opaque app whose fields could hide one, as the Mac does.
  package func insert(
    _ text: String, after _: String?, windowTitle _: String?, security: TargetSecurity
  ) async throws {
    let secure = security.conceals(inAXOpaqueApp: false)
    // The words go to the keyboard that asked for them. If the user has
    // moved on — another app's keyboard is the one on screen now — they go
    // to the clipboard rather than into a field nobody dictated into.
    let current = onScreen
    let address = presser()
    let recipient = address.keyboard ?? current
    guard let current, recipient == current else {
      Self.log.notice("result → copied: no keyboard on screen for \(recipient ?? "anyone", privacy: .public)")
      try await copyOut(text, secure: secure)
    }
    let result = DictationResult(
      id: UUID(),
      text: text,
      deliveredAt: Date(),
      recipient: recipient,
      controllerID: address.controllerID,
      documentID: address.documentID
    )
    if try await deliver(result) {
      Self.log.notice("result \(result.id, privacy: .public) → inserted by \(current, privacy: .public)")
      return
    }
    Self.log.notice("result \(result.id, privacy: .public) → copied: not taken by \(current, privacy: .public)")
    try await copyOut(text, secure: secure)
  }

  /// The keyboard has no other focus to insert at: a voice command's typed
  /// step goes where a dictation's words would.
  package func insertAtFocus(_ text: String) async throws {
    try await insert(text, after: nil, windowTitle: nil, security: .ordinary)
  }

  private func pending(_ id: UUID) -> Bool {
    store.read(DictationResult.self, forKey: BlurtShared.Key.result)?.id == id
  }

  /// Subscribe before posting so even an immediate insertion wakes the app.
  /// A Darwin signal carries no identity. Only removal of this result counts.
  @MainActor
  private func deliver(_ result: DictationResult) async throws -> Bool {
    let (signals, wake) = AsyncStream.makeStream(of: Void.self, bufferingPolicy: .bufferingNewest(1))
    let observer = store.observe(BlurtShared.Signal.resultTaken) { wake.yield(()) }
    defer {
      withExtendedLifetime(observer) { wake.finish() }
      // On timeout or cancellation retract only our own outstanding words.
      if pending(result.id) { store.remove(forKey: BlurtShared.Key.result) }
    }
    try Task.checkCancellation()
    store.write(result, forKey: BlurtShared.Key.result)
    store.post(BlurtShared.Signal.result)
    return try await withThrowingTaskGroup(of: Bool.self) { group in
      group.addTask {
        for await _ in signals where !pending(result.id) { return true }
        throw CancellationError()
      }
      group.addTask {
        let waitClock: any Clock<Duration> = clock
        return try await poll(result.id, on: waitClock)
      }
      defer { group.cancelAll() }
      return try await group.next() ?? false
    }
  }

  /// A missed signal or an older keyboard still gets the original polling,
  /// one re-signal and the same delivery deadline.
  private func poll<C: Clock<Duration>>(_ id: UUID, on clock: C) async throws -> Bool {
    let posted = clock.now
    let deadline = posted.advanced(by: .seconds(Self.deliveryTimeout))
    var resignalled = false
    while clock.now < deadline {
      try await clock.sleep(for: Self.deliveryPoll)
      guard pending(id) else {
        return true
      }
      if !resignalled, posted.duration(to: clock.now) >= .seconds(Self.resignalAfter) {
        resignalled = true
        store.post(BlurtShared.Signal.result)
      }
    }
    return false
  }

  /// The words to the clipboard, and the quiet "Copied" outcome. A password
  /// field's words are kept to this phone (off Universal Clipboard) and expire,
  /// so the secret doesn't sit there for whatever reads the clipboard next.
  private func copyOut(_ text: String, secure: Bool) async throws -> Never {
    await MainActor.run {
      let pasteboard = pasteboardName.flatMap { UIPasteboard(name: .init(rawValue: $0), create: true) } ?? .general
      if secure {
        pasteboard.setItems(
          [[UTType.utf8PlainText.identifier: text]],
          options: [.localOnly: true, .expirationDate: Date().addingTimeInterval(Self.secureClipboardLifetime)]
        )
      } else {
        pasteboard.string = text
      }
    }
    throw BlurtError.noEditableTarget
  }
}
