import AVFoundation
import BlurtEngine
import BlurtiOSCore
import Foundation
import UIKit

// MARK: - The listening window, from the app's side
//
// Every way to the microphone — the switch, the keyboard's hop, the app
// coming to the front — asks the window here, and the window asks back when
// a dictation has to end for it.

extension DictationCoordinator {
  /// Finish Later opens the tabs without completing keyboard setup.
  var setupComplete: Bool {
    connected
      && SetupProgress.complete(
        consented: AIConsent.isGranted(in: defaults),
        microphoneGranted: AVAudioApplication.shared.recordPermission == .granted,
        keyboard: keyboardStatus
      )
  }

  /// `blurt://setup?need=<what>`: what the keyboard is missing.
  private static func need(of url: URL) -> String? {
    URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems?.first { $0.name == "need" }?.value
  }

  /// Asks for a window. Foreground only — this is what `blurt://start`
  /// arrives to do; the machine refuses an ask from the background and
  /// refreshes a window already open. Not without a usable key: an open window
  /// whose every press fails quietly would look like a keyboard that ignores
  /// taps, and returning to the host would bounce the user in a loop.
  func startListening() async {
    apiKey.refreshStatus()
    needsKey = !apiKey.hasAPIKey || apiKey.isKeyRejected
    guard !needsKey else {
      return
    }
    // Every way to the microphone comes through here — the switch, the
    // keyboard's `blurt://start`, and the app coming to the front — so this
    // one gate covers them all.
    needsConsent = !AIConsent.isGranted(in: defaults)
    guard !needsConsent else {
      return
    }
    guard await AVAudioApplication.requestRecordPermission() else {
      microphoneDenied = true
      cancelReturn()
      startedFromKeyboard = false
      return
    }
    microphoneDenied = false
    publishKeyboardAccess()
    window.open()
  }

  /// Restore an interrupted window independently of hands-free auto-start.
  func startSessionIfReady() async {
    let turnedOff = SessionAutoStart.isTurnedOff(in: defaults)
    window.foregrounded(turnedOff: turnedOff)
    guard
      SessionAutoStart.shouldStart(
        windowOpen: window.isOn,
        setupComplete: setupComplete,
        handsFree: store.autoDictate,
        turnedOff: turnedOff
      )
    else {
      return
    }
    await startListening()
  }

  /// An explicit start also clears the opt-out from hands-free auto-start.
  func turnSessionOn() async {
    SessionAutoStart.setTurnedOff(false, in: defaults)
    await startListening()
  }

  /// The switch turned off: closed now, and left off until the user asks again.
  func turnSessionOff() {
    SessionAutoStart.setTurnedOff(true, in: defaults)
    stopListening()
  }

  /// The user agreed in `ConsentView`: record it and carry on opening the
  /// window they asked for.
  func grantConsent() async {
    AIConsent.grant(in: defaults)
    needsConsent = false
    await startListening()
  }

  /// Clears a pending keyboard hop return when the user dismisses consent
  /// without agreeing, so a later session open never bounces back unexpectedly.
  func declineConsent() {
    needsConsent = false
    cancelReturn()
    startedFromKeyboard = false
  }

  /// Closes the window. A dictation in flight is cancelled first, upload and
  /// all (the machine's `endUtterance(keepWords: false)`): closing the feed
  /// alone would end the utterance and let the request complete, transcribing
  /// (and billing) audio nobody asked for.
  func stopListening() {
    cancelReturn()
    startedFromKeyboard = false
    window.close()
  }

  /// Settings changed the window's length: the window that is open takes it.
  func windowMinutesChanged() {
    window.windowMinutesChanged()
  }

  /// The window is pausing or closing with a dictation in flight. Its words
  /// still count when the window ends on its own — its time ran out, a call
  /// took the microphone — so that releases; the user's own stop cancels.
  /// The session decides on its turn: a recording is released and its words
  /// land (on the clipboard when no keyboard is up); a mic still coming up
  /// finishes, then releases a capture too short to transcribe; anything
  /// later is untouched. Under a background task, since the host app may
  /// have put Blurt in the background by now; the next terminal phase ends it.
  func endUtterance(keepWords: Bool) async {
    window.backgroundTasks.begin(Self.releaseTask)
    if keepWords {
      await session.release()
    } else {
      await session.cancel()
    }
  }

  func handle(_ url: URL) {
    if TermPack.looksLikePack(url) {
      do {
        pendingTermPack = try TermPack.from(url)
      } catch {
        termPackError = error
      }
      return
    }
    if BlurtShared.isSetup(url) {
      let need = Self.need(of: url)
      Self.log.notice("setup hop need=\(need ?? "none", privacy: .public)")
      DeviceTrace.record("hop", ["need": need ?? ""])
      needsFullAccess = need == BlurtShared.fullAccessNeed
      return
    }
    guard BlurtShared.isStart(url) else {
      return
    }
    let reason = BlurtShared.hopReason(url)
    let keyboardHop = store.takeKeyboardHop(url, now: now())
    let host = keyboardHop ? BlurtShared.hopHost(url) : nil
    Self.log.notice(
      "start hop reason=\(reason?.rawValue ?? "none", privacy: .public) host=\(host ?? "none", privacy: .public)"
    )
    DeviceTrace.record("hop", ["reason": reason?.rawValue ?? "", "host": host ?? ""])
    // A cold launch may already be active when SwiftUI delivers the link.
    startedFromKeyboard = keyboardHop ? host != Bundle.main.bundleIdentifier : appState() != .active
    // The keyboard was in another app: go back to it once the window is
    // open. Not when it was Blurt's own box, which iOS would not return to.
    cancelReturn()
    if startedFromKeyboard { returnHost = host }
    // The keyboard's mic asked for a session: that undoes an earlier off.
    SessionAutoStart.setTurnedOff(false, in: defaults)
    Task {
      if keyboardHop, reason == .noKey, sharesKeyboardAccess {
        await account.keyWasRejected()
        publishKeyboardAccess()
      }
      await startListening()
    }
  }

  // MARK: The way back

  /// Every record the window publishes, read for the return: open and the
  /// mic staying live → go back; open but the keeper not up → go back at the
  /// cap; closed after a window was seen → the open failed, stay.
  func recordPublished(_ record: ListeningState) {
    #if DEBUG
      DictationActivity(phase, listening: record.window == .open).report()
    #endif
    guard returnHost != nil else {
      return
    }
    switch record.window {
    case .opening, .open, .interrupted, .closing:
      returnSawWindow = true

    case .closed:
      if returnSawWindow {
        Self.log.notice("hop return dropped: the window closed")
        cancelReturn()
      }
      return
    }
    let keeperExpected = expectsKeeper ?? (window.pictureInPictureKeeper != nil)
    if HopReturn.isReady(record, keeperExpected: keeperExpected) {
      returnToHost()
    } else if record.window == .open, returnCap == nil {
      returnCap = Task { [weak self] in
        guard let self else {
          return
        }
        try? await clock.sleep(for: .seconds(BlurtShared.hopReturnCap))
        guard !Task.isCancelled, returnHost != nil, window.isOn else {
          return
        }
        Self.log.notice("hop return at the cap: the keeper is not up yet")
        returnToHost()
      }
    }
  }

  /// Asks iOS for the host app, once. Refused (the call is not there on
  /// this iOS), the app stays in front with its "◀" hint.
  private func returnToHost() {
    guard let host = returnHost else {
      return
    }
    cancelReturn()
    let opened = hostReturner(host)
    Self.log.notice("hop return host=\(host, privacy: .public) \(opened ? "opened" : "refused", privacy: .public)")
    DeviceTrace.record("return", ["host": host, "opened": String(opened)])
    if opened {
      startedFromKeyboard = false
    } else {
      manualReturnHost = host
    }
  }

  func cancelReturn() {
    manualReturnHost = nil
    returnHost = nil
    returnSawWindow = false
    returnCap?.cancel()
    returnCap = nil
  }

  func beginWindowUtterance() {
    guard !windowUtteranceOpen else {
      return
    }
    windowUtteranceOpen = true
    window.utteranceStarted()
  }

  func endWindowUtterance() {
    guard windowUtteranceOpen else {
      return
    }
    windowUtteranceOpen = false
    window.utteranceEnded()
  }

  /// The app has left the front — the user went back themselves, or the
  /// return did it: the hop's hints and its return are over.
  func sceneLeft() {
    startedFromKeyboard = false
    needsFullAccess = false
    cancelReturn()
  }
}
