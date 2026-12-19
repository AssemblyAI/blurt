import Foundation
import UIKit

/// Commands and results for one keyboard controller. Retries keep the original
/// command ID and a second delivery of the same result never inserts twice.
@MainActor
final class KeyboardMailbox {
  private let store: SharedStore
  private let controllerID: String
  private(set) var lastResultID: UUID?
  /// The last command written, kept whole for the handshake's resend: the
  /// same id and stamp again, so an app that did read it ignores the copy.
  private(set) var lastCommand: KeyboardCommand?
  /// Where commands go: the App Group (`store`), or a test's capture.
  var transport: (KeyboardCommand) -> Void

  init(store: SharedStore, controllerID: String) {
    self.store = store
    self.controllerID = controllerID
    transport = { command in
      store.write(command, forKey: BlurtShared.Key.command)
      store.post(BlurtShared.Signal.command)
    }
  }

  /// Writes one command to the app. Only a press primes the request with the
  /// field's text; a release or a cancel carries none of it across, and
  /// names the dictation it ends so an ending can't land on a later one. A
  /// press into a password field carries none of it either, and says so.
  func send(
    _ kind: KeyboardCommand.Kind, dictation: UUID?, proxy: (any UITextDocumentProxy)?, stateSequence: UInt64?, now: Date
  ) -> KeyboardCommand {
    let isPress = kind == .press
    // A draft opts into the same private handling as secure input. Neither the
    // draft nor an individual take belongs in the App Group or later prompts.
    let isSecure = isPress && (proxy?.isPasswordField == true || proxy?.isVoiceNote == true)
    let readsField = isPress && !isSecure
    let command = KeyboardCommand(
      id: UUID(),
      kind: kind,
      priorText: readsField ? proxy?.documentContextBeforeInput : nil,
      selectedText: readsField ? proxy?.selectedText : nil,
      sentAt: now,
      keyboard: KeyboardProcess.id,
      seq: KeyboardProcess.nextSequence(),
      controllerID: controllerID,
      documentID: proxy?.documentIdentifier,
      dictationID: dictation,
      stateSequence: stateSequence,
      isSecure: isPress ? isSecure : nil
    )
    lastCommand = command
    transport(command)
    KeyboardLog.wrote(command, resend: false)
    return command
  }

  /// The same command again — the id, the stamp, the text — so an app that
  /// did read it answers it as before and one that missed it takes it now.
  func resend(_ id: UUID) {
    guard let command = lastCommand, command.id == id else {
      return
    }
    transport(command)
    KeyboardLog.wrote(command, resend: true)
  }

  func receive(
    into proxy: (any UITextDocumentProxy)?, now: Date, insert: (String, any UITextDocumentProxy) -> Void
  ) {
    guard let result = store.read(DictationResult.self, forKey: BlurtShared.Key.result) else {
      return
    }
    guard result.id != lastResultID else {
      return
    }
    guard let proxy else {
      KeyboardLog.result(result.id, inserted: false, why: "no field")
      return
    }
    guard now.timeIntervalSince(result.deliveredAt) < KeyboardModel.resultFreshnessWindow else {
      KeyboardLog.result(result.id, inserted: false, why: "stale")
      return
    }
    guard result.recipient == nil || result.recipient == KeyboardProcess.id else {
      KeyboardLog.result(result.id, inserted: false, why: "for \(result.recipient ?? "")")
      return
    }
    // The right process, but maybe not the right field: the user may have
    // tapped into another while the words were being transcribed, and iOS
    // can keep this controller for it. Left in the store, not taken — the
    // app copies the words out when the field they were for never takes them.
    guard result.isFor(controllerID: controllerID, documentID: proxy.documentIdentifier) else {
      KeyboardLog.result(result.id, inserted: false, why: "for another field")
      return
    }
    lastResultID = result.id
    // Taken out of the store once inserted, so no other keyboard process —
    // each host app runs its own — can insert the same words again; the app
    // watches for this removal to know the words landed.
    store.remove(forKey: BlurtShared.Key.result)
    insert(result.text, proxy)
    KeyboardLog.result(result.id, inserted: true, why: result.recipient == nil ? "for whoever is up" : "addressed here")
  }
}
