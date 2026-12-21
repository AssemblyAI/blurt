import Foundation
import Testing

@testable import BlurtiOSCore

/// The latch over a dictation this keyboard didn't start, the stop and its
/// timing, the × and the record's changes, driven through the model. The
/// press and its answers are in `KeyboardModelGateTests.swift`.
@Suite("Keyboard model: the latch, the stop and the record", .serialized)
@MainActor
struct KeyboardModelLatchTests {
  /// This test's own App Group: a fresh scratch suite each test, since
  /// Swift Testing runs every test on a new instance of the suite.
  let store = SharedStore.scratch()

  @Test("one tap finishes a dictation started elsewhere by its ID")
  func foreignLatches() {
    let rig = KeyboardRig(store: store)
    let model = rig.model
    let dictation = UUID()
    model.apply(snapshot(.recording, dictation: dictation))
    #expect(model.handshake.isIdle)
    model.tapMic()
    #expect(rig.commands.sent.map(\.kind) == [.release])
    #expect(rig.commands.sent.last?.dictationID == dictation)
    rig.answer(.stopped(dictation))
    #expect(model.handshake.isIdle)
  }

  @Test("a tap during an unnamed recording sends no command")
  func unnamedInFlight() {
    let rig = KeyboardRig(store: store)
    rig.model.apply(snapshot(.recording))
    rig.model.tapMic()
    #expect(rig.commands.sent.isEmpty)
    #expect(rig.model.handshake.isIdle)
  }

  @Test("a busy response leaves the existing dictation running until the next tap")
  func busy() {
    let rig = KeyboardRig(store: store)
    let model = rig.model
    model.tapMic()
    let theirs = UUID()
    rig.answer(.busy(theirs))
    #expect(model.handshake.state == .foreign(dictation: theirs))
    #expect(rig.commands.sent.map(\.kind) == [.press])
    // Their dictation shows as the app publishes it; the next tap stops it.
    model.apply(snapshot(.recording, dictation: theirs))
    model.tapMic()
    #expect(rig.commands.sent.map(\.kind) == [.press, .release])
    #expect(rig.commands.sent.last?.dictationID == theirs)
  }

  @Test("ack notListening: the press is refused, the line says why, and the next tap opens Blurt with the reason")
  func notListening() {
    let rig = KeyboardRig(store: store)
    let model = rig.model
    let (hops, window) = rig.capturingHops()
    defer { window.isHidden = true }
    model.tapMic()
    rig.answer(.notListening(.interrupted))
    #expect(model.handshake.unreadyReason == .interrupted)
    #expect(model.statusLine == VoiceNotice.Line(text: VoiceNotice.Copy.interrupted, tapOpens: .hop(.interrupted)))
    model.tapMic()
    #expect(hops.opened == [BlurtShared.startURL(reason: .interrupted)])
    #expect(rig.commands.sent.map(\.kind) == [.press])
  }

  @Test("a stop during connecting is a release at once: a second tap before the mic is up")
  func releaseWhileConnecting() {
    let rig = KeyboardRig(store: store)
    let model = rig.model
    model.tapMic()
    let dictation = UUID()
    rig.answer(.started(dictation))
    model.apply(snapshot(.connecting, dictation: dictation))
    model.tapMic()
    #expect(rig.commands.sent.map(\.kind) == [.press, .release])
    #expect(rig.commands.sent.last?.dictationID == dictation)
    #expect(model.handshake.stopID != nil)
  }

  @Test("a second tap before the answer releases the moment the answer names the dictation")
  func secondTapBeforeAnswer() {
    let rig = KeyboardRig(store: store)
    let model = rig.model
    let start = Date()
    model.now = { start }
    model.tapMic()
    model.now = { start.addingTimeInterval(1.1) }
    model.tapMic()
    #expect(rig.commands.sent.map(\.kind) == [.press])
    let dictation = UUID()
    rig.answer(.started(dictation))
    #expect(rig.commands.sent.map(\.kind) == [.press, .release])
    #expect(rig.commands.sent.last?.dictationID == dictation)
  }

  @Test("recording waits for an explicit finish tap")
  func waitForFinish() {
    let rig = KeyboardRig(store: store)
    let model = rig.model
    let dictation = rig.latchRecording()
    let later = model.now().addingTimeInterval(5)
    model.now = { later }
    model.tick()
    #expect(model.voiceState.accessibilityLabel == "Finish dictation")
    #expect(rig.commands.sent.map(\.kind) == [.press])
    model.tapMic()
    #expect(rig.commands.sent.map(\.kind) == [.press, .release])
    #expect(rig.commands.sent.last?.dictationID == dictation)
  }

  @Test("× cancels the transcription on either side of the release acknowledgement", arguments: [true, false])
  func cancelTranscription(ackFirst: Bool) {
    let rig = KeyboardRig(store: store)
    let model = rig.model
    let id = rig.latchRecording()
    model.tapMic()
    let release = rig.commands.sent.last
    if ackFirst { rig.answer(.stopped(id)) }
    model.apply(snapshot(.processing, dictation: id))
    model.cancel()
    #expect(rig.commands.sent.map(\.kind) == [.press, .release, .cancel])
    #expect(rig.commands.sent.last?.dictationID == id)
    if !ackFirst, let release { rig.answer(.stopped(id), to: release) }
    #expect(model.handshake.stopID == rig.commands.sent.last?.id)
    rig.answer(.cancelled(id))
    #expect(model.handshake.isIdle)
  }

  @Test("cancel names the dictation and waits for the app’s answer")
  func cancel() {
    let rig = KeyboardRig(store: store)
    let model = rig.model
    let dictation = rig.latchRecording()
    model.cancel()
    #expect(rig.commands.sent.map(\.kind) == [.press, .cancel])
    #expect(rig.commands.sent.last?.dictationID == dictation)
    #expect(!model.handshake.isIdle)
    rig.answer(.cancelled(dictation))
    #expect(model.handshake.isIdle)
    // At rest the × sends nothing.
    model.cancel()
    #expect(rig.commands.sent.count == 2)
  }

  @Test("the record closing ends a press out or a latch, never a dictation this keyboard owns; a lapsed lease ends all")
  func recordChanges() {
    let pressing = KeyboardRig(store: store)
    pressing.model.tapMic()
    KeyboardRig.listening(false, in: store)
    pressing.model.stateChanged()
    #expect(pressing.model.handshake.unreadyReason == .sessionOff)
    #expect(pressing.model.statusLine?.text == VoiceNotice.Copy.tapToOpen)
    #expect(!pressing.model.isReady)
    // Owned: the app is alive to end the dictation itself.
    let owned = KeyboardRig(store: store)
    let dictation = owned.latchRecording()
    KeyboardRig.record(.closed, in: store, now: owned.model.now(), reason: .sessionOff)
    owned.model.stateChanged()
    #expect(owned.model.handshake.state == .owned(dictation: dictation, phase: .recording))
    // The lease lapsed: the app is suspended or gone, and so is its dictation.
    KeyboardRig.record(.open, in: store, now: owned.model.now(), micLive: true, age: ListeningState.lease + 1)
    owned.model.stateChanged()
    #expect(owned.model.handshake.unreadyReason == .suspended)
    #expect(owned.model.statusLine == VoiceNotice.Line(text: VoiceNotice.Copy.tapToOpen, tapOpens: .hop(.suspended)))
    // Ready again, with the app's picture settled, the handshake rests and a
    // tap presses.
    KeyboardRig.listening(true, in: store)
    owned.model.stateChanged()
    owned.model.apply(snapshot(.idle))
    #expect(owned.model.handshake.isIdle && owned.model.isReady && owned.model.statusLine == nil)
    owned.model.tapMic()
    #expect(owned.commands.sent.last?.kind == .press)
  }

  @Test("a phase in flight with the app's lease lapsed is a picture of nothing: idle, no mic nobody can stop")
  func inFlightWithAppGone() {
    let rig = KeyboardRig(store: store)
    let model = rig.model
    KeyboardRig.record(.open, in: store, now: model.now(), micLive: true, age: ListeningState.lease + 1)
    model.apply(snapshot(.recording, dictation: UUID()))
    #expect(model.snapshot.state == .idle)
    #expect(!model.isReady)
    // A notice still shows for its dwell, whoever published it.
    model.apply(snapshot(.copied))
    #expect(model.snapshot.state == .copied)
  }
}
