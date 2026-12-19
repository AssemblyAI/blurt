import BlurtEngine
import Foundation
import Testing

@testable import BlurtiOSCore

@Suite("Keyboard model: the mic, the phase and results", .serialized)
@MainActor
struct KeyboardModelProtocolTests {
  /// This test's own App Group: a fresh scratch suite each test, since
  /// Swift Testing runs every test on a new instance of the suite.
  let store = SharedStore.scratch()

  @Test("a tap presses and latches; answered, the next tap releases the dictation by its id")
  func tapThenTap() {
    let rig = KeyboardRig(store: store)
    let model = rig.model
    let commands = rig.commands
    model.tapMic()
    #expect(commands.sent.map(\.kind) == [.press])
    #expect(!model.gate.isIdle)
    let dictation = UUID()
    rig.answer(.started(dictation))
    let release = rig.tapToStop(dictation)
    #expect(commands.sent.map(\.kind) == [.press, .release])
    #expect(release?.dictationID == dictation)
  }

  @Test("a dictation started elsewhere, named by the app, latches on the finger so one tap stops it")
  func latchOnInFlight() {
    let rig = KeyboardRig(store: store)
    let model = rig.model
    let commands = rig.commands
    let dictation = UUID()
    model.apply(snapshot(.recording, dictation: dictation))
    #expect(model.gate.isIdle)
    model.tapMic()
    #expect(commands.sent.map(\.kind) == [.release])
    #expect(commands.sent.last?.dictationID == dictation)
  }

  @Test("a press while transcribing is refused rather than dropped by the engine")
  func noPressWhileProcessing() {
    let rig = KeyboardRig(store: store)
    let model = rig.model
    let commands = rig.commands
    model.apply(snapshot(.processing, dictation: UUID()))
    model.tapMic()
    #expect(commands.sent.isEmpty)
    #expect(model.gate.isIdle)
  }

  @Test("back on screen mid-transcription, the same phase starts the notice clock the leave stopped")
  func noticeClockAfterReturn() throws {
    let rig = KeyboardRig(store: store)
    let model = rig.model
    let transcribing = snapshot(.processing, dictation: UUID())
    model.apply(transcribing)
    #expect(model.timers.noticeClock != nil)
    model.disappeared()
    #expect(model.timers.noticeClock == nil, "stopped, and gone: a cancelled task would read as still running")
    model.apply(transcribing)
    let restarted = try #require(model.timers.noticeClock)
    #expect(!restarted.isCancelled)
    model.detach()
    #expect(model.timers.noticeClock == nil)
  }

  @Test(
    "leaving the screen releases a recording this keyboard owns, and ends its presence once that is answered")
  func disappearEndsDictation() {
    let rig = KeyboardRig(store: store)
    let model = rig.model
    let commands = rig.commands
    model.appeared()
    let dictation = rig.latchRecording()
    model.disappeared()
    #expect(commands.sent.map(\.kind) == [.press, .release])
    #expect(commands.sent.last?.dictationID == dictation)
    // Presence holds behind the release (DESIGN.md: leaving with a stop
    // out), so the app's watchdog has nothing to release a second time.
    #expect(store.keyboardSeenAt != nil)
    #expect(store.keyboardPresence?.onScreen == true)
    // The gate comes up with the app's answer, and presence ends with it.
    rig.answer(.stopped(dictation))
    #expect(model.gate.isIdle)
    #expect(store.keyboardSeenAt == nil)
    #expect(store.keyboardPresence?.onScreen == false)
  }

  @Test(
    "A relayed dictation fits the live selection and the text after it",
    arguments: [
      ("today", ".", "tomorrow.", "We can meet tomorrow."),
      ("before", " Monday.", "after.", "We can meet after Monday."),
      ("around ", "5 pm.", "just before.", "We can meet just before 5 pm."),
      ("today.", " Call me.", "next week.", "We can meet next week. Call me."),
    ])
  func replacement(selected: String, following: String, text: String, expected: String) {
    let rig = KeyboardRig(store: store)
    rig.proxy.before = "We can meet "
    rig.proxy.selected = selected
    rig.proxy.after = following
    store.write(
      DictationResult(id: UUID(), text: text, deliveredAt: Date(), recipient: nil),
      forKey: BlurtShared.Key.result
    )
    rig.model.resultArrived()
    #expect(rig.proxy.selected == nil)
    #expect(rig.proxy.before + rig.proxy.after == expected)
    #expect(rig.model.canUndoDictation)
    rig.model.undoDictation()
    #expect(rig.proxy.before == "We can meet " + selected)
    #expect(rig.proxy.after == following)
    #expect(!rig.model.canUndoDictation)
  }

  @Test("A password field supplies neither edge for spacing")
  func secureInsertion() {
    let rig = KeyboardRig(store: store)
    rig.proxy.isSecureTextEntry = true
    rig.proxy.before = "a"
    rig.proxy.after = "b"
    rig.model.insertDictation("word.", into: rig.proxy)
    #expect(rig.proxy.before == "aword.")
    #expect(!rig.model.canUndoDictation)
  }

  @Test("a result is inserted once, only while fresh, only if addressed here")
  func results() {
    let rig = KeyboardRig(store: store)
    let model = rig.model
    let proxy = rig.proxy
    proxy.before = "Hi"
    func deliver(_ text: String, to recipient: String?, age: TimeInterval = 0) {
      store.write(
        DictationResult(id: UUID(), text: text, deliveredAt: Date().addingTimeInterval(-age), recipient: recipient),
        forKey: BlurtShared.Key.result
      )
    }
    deliver("one", to: nil)
    model.resultArrived()
    #expect(proxy.before == "Hi one")
    #expect(store.read(DictationResult.self, forKey: BlurtShared.Key.result) == nil)
    deliver("two", to: nil, age: 20)
    model.resultArrived()
    #expect(proxy.before == "Hi one")
    deliver("three", to: "someone-else")
    model.resultArrived()
    #expect(proxy.before == "Hi one")
    deliver("four", to: KeyboardProcess.id)
    model.resultArrived()
    #expect(proxy.before == "Hi one four")
    model.undoDictation()
    model.undoDictation()
    #expect(proxy.before == "Hi one")
  }

  /// #346: the words were for the field the dictation was made in. Tapping
  /// into another while they are transcribed — iOS keeping this controller
  /// for it, or a new one coming up in the same process — must not move them.
  @Test("a result for another field in this process is left for the app to copy out")
  func resultForAnotherField() {
    let rig = KeyboardRig(store: store)
    let model = rig.model
    let proxy = rig.proxy
    let fieldA = proxy.documentIdentifier
    func deliver(_ text: String, controller: String?, document: UUID?) {
      store.write(
        DictationResult(
          id: UUID(),
          text: text,
          deliveredAt: Date(),
          recipient: KeyboardProcess.id,
          controllerID: controller,
          documentID: document
        ),
        forKey: BlurtShared.Key.result
      )
    }
    // The same controller, now over field B.
    proxy.documentIdentifier = UUID()
    deliver("for A", controller: model.controllerID, document: fieldA)
    model.resultArrived()
    #expect(proxy.before.isEmpty)
    // Not taken: the app sees it still there and copies it out at its timeout.
    #expect(store.read(DictationResult.self, forKey: BlurtShared.Key.result)?.text == "for A")
    // Another controller in this process — a new one for field B — leaves it too,
    // including on appearing, which looks for words that landed while away.
    let other = KeyboardRig(store: store, proxy: proxy)
    other.model.resultArrived()
    deliver("for A", controller: model.controllerID, document: nil)
    other.model.resultArrived()
    #expect(proxy.before.isEmpty)
    // Back over field A, the words go in.
    proxy.documentIdentifier = fieldA
    deliver("for A", controller: model.controllerID, document: fieldA)
    model.resultArrived()
    #expect(proxy.before == "for A")
    #expect(store.read(DictationResult.self, forKey: BlurtShared.Key.result) == nil)
  }

  @Test("a result naming no field — an older app build — goes to whichever field is up")
  func resultForNoField() {
    #expect(
      DictationResult(id: UUID(), text: "x", deliveredAt: Date(), recipient: nil)
        .isFor(controllerID: "any", documentID: UUID()))
    let id = UUID()
    let onlyController = DictationResult(
      id: UUID(), text: "x", deliveredAt: Date(), recipient: nil, controllerID: "c", documentID: nil
    )
    #expect(onlyController.isFor(controllerID: "c", documentID: id))
    #expect(!onlyController.isFor(controllerID: "d", documentID: id))
  }
}
