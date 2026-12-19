import BlurtEngine
import Foundation
import Observation
import UIKit

/// The keyboard's state and its side of the conversation with the app: it
/// sends press / release / cancel with the text around the cursor, shows the
/// phase the app publishes, and inserts the words that come back.
///
/// The press is `PressHandshake`'s: every finger event, signal and clock tick
/// goes in as one of its events, and the actions it answers are carried out
/// here (`KeyboardModel+Handshake.swift`). The mic key's tap-versus-hold rule
/// is the engine's own `DictationKeyGate`, driven by the finger instead of a
/// modifier key — the handshake says when a touch is the gate's, and is fed
/// the same stamps, so the two agree.
@MainActor
@Observable
package final class KeyboardModel {
  /// How old a result may be and still be inserted. Darwin notifications are
  /// held for a suspended process and delivered when it resumes, so the
  /// keyboard inside the app the user *left* hears about a dictation done
  /// elsewhere minutes later; anything older than this is not its to insert.
  package static let resultFreshnessWindow: TimeInterval = 10
  /// The phone's word list is re-read at most this often. Contacts change by
  /// the day, and reading thousands of them on every appearance is what the
  /// keyboard's memory budget cannot afford.
  package static let lexiconRefreshInterval: TimeInterval = 60 * 60
  /// A press or a stop the app has not answered is re-signalled once (a
  /// Darwin notification can be missed), after this long — the handshake's
  /// retry delay, well inside its deadlines.
  package static let commandRetryDelay: Duration = .milliseconds(600)
  /// How long a keyboard that left the screen with its own release or cancel
  /// still out keeps its presence record on screen while it waits for the
  /// app's answer: the stop's own deadline (`BlurtShared.stopDeadline`). The
  /// record going off screen is what the app's watchdog reads as a dead
  /// keyboard, and the dictation this keyboard is ending itself must not be
  /// released a second time by the watchdog racing its command
  /// (`disappeared`, DESIGN.md › The two processes: leaving with a stop out).
  package static let leaveGrace: TimeInterval = BlurtShared.stopDeadline

  /// The App Group this keyboard talks to the app over: `live` from the
  /// keyboard's controller, a scratch suite of its own in a test.
  package let store: SharedStore
  var localRecording: KeyboardRecording?
  var localError: String?
  var keyboardReady = false
  @ObservationIgnored package var saveKeyboardResult: ((KeyboardResult) -> Bool)?
  @ObservationIgnored var appearedAt: Date?
  @ObservationIgnored var localTouch: Duration?
  @ObservationIgnored var localRecent = RecentDictations()
  @ObservationIgnored package var makeRecorder: (() -> (any KeyboardRecorder)?)?
  @ObservationIgnored package var makeTranscriber: (() -> (any TranscriberProtocol)?)?
  package var snapshot = PhaseSnapshot.idle
  /// The app's readiness record as last read (`store.listeningState`):
  /// at every appearance, signal, heartbeat and tap. Nil until an app has
  /// written one, or without Full Access.
  package var listeningState: ListeningState?
  /// The keyboard's press, as a state machine (`PressHandshake`). Observable,
  /// so the status line and the picture follow it.
  package var handshake = PressHandshake(retryDelay: KeyboardModel.commandRetryDelay / .seconds(1))
  /// The press went out and the app has not answered: the element works
  /// from this moment, not from the app's first phase.
  package var showsConnecting = false
  /// The last `.error` the app published, kept for the status line after the
  /// ring's dwell settles the picture back to idle; cleared by the next tap.
  package var heldError: PhaseSnapshot?
  /// Only the most recent insertion in this field can be undone.
  var lastDictation: DictationEdit?
  /// Whether a press would record now, as the readiness record says
  /// (`readListeningState`). A preview sets it by hand with no record behind it.
  package var isListening = false
  package var hasFullAccess = false
  package let suggestions = KeyboardSuggestions()
  /// Bumped by the notice clock so the status line's timed rows — the
  /// countdown, the transcription's patience — are read again.
  package var noticeTick = 0
  /// The app's styles as the bar lists them, this keyboard's own pick on top
  /// until the app applies it (`readStyleMenu`). Nil until the app has
  /// published them, and without Full Access.
  package var styleMenu: StyleMenu?
  /// The menu is showing the output style picker (`toggleStylePicker`).
  package var stylePickerOpen = false
  // Internal, not private: the model's typing, mic, phase, handshake,
  // presence and notice halves live in KeyboardModel+*.swift.
  @ObservationIgnored package weak var controller: UIInputViewController?
  @ObservationIgnored package var observers: [DarwinObserver] = []
  /// Whether this controller is currently on screen; off-screen instances must not consume `Key.result`.
  @ObservationIgnored package var isOnScreen = true
  @ObservationIgnored package var gate = DictationKeyGate()
  @ObservationIgnored package var lastResultID: UUID?
  @ObservationIgnored package var heartbeat: Task<Void, Never>?
  /// The leave held back behind a stop still out (`disappeared`): ends
  /// presence at `leaveGrace` unless the app's answer, or a return to the
  /// screen, gets there first.
  @ObservationIgnored package var leaving: Task<Void, Never>?
  @ObservationIgnored package var noticeDwell: Task<Void, Never>?
  /// The one-shot ticks at the handshake's retry delay and deadline while a
  /// press or stop is out, and the command they are for.
  @ObservationIgnored package var ticks: [Task<Void, Never>] = []
  @ObservationIgnored package var ticking: UUID?
  /// The status line's timer: every second through a recording's last
  /// stretch, once a transcription has run past its patience.
  @ObservationIgnored package var noticeClock: Task<Void, Never>?
  /// This controller — one per host field — within the process (`KeyboardProcess.id`).
  @ObservationIgnored package let controllerID = UUID().uuidString
  /// The app this keyboard is up in (`HostApp.bundleID`), read on each
  /// appearance; the hop carries it so the app can come back to it.
  @ObservationIgnored package var hostBundleID: String?
  /// The last command written, kept whole for the handshake's resend: the
  /// same id and stamp again, so an app that did read it ignores the copy.
  @ObservationIgnored package var lastCommand: KeyboardCommand?
  /// When the finger touched the mic, on the clock the gate is fed.
  @ObservationIgnored package var touchDown: Duration?
  /// The clock, injected so a test can move it: the handshake's stamps and
  /// deadlines, the gate's stamps and every freshness check read it.
  @ObservationIgnored package var now: () -> Date = { Date() }
  /// What the model's timers sleep on — the handshake's ticks, the notice's
  /// dwell and clock, the leave's grace and the heartbeat —
  /// so a test steps them instead of waiting them out. Real time otherwise.
  @ObservationIgnored package var clock: any Clock<Duration> = ContinuousClock()
  @ObservationIgnored private let clockStart = Date()

  #if DEBUG
    /// How `openApp` asks the application object, once the responder chain
    /// reaches it: a test's capture in place of really opening the app.
    @ObservationIgnored var urlOpener: (UIApplication, URL) -> Void = { application, url in
      application.open(url, options: [:], completionHandler: nil)
    }
  #endif

  /// Where commands go: the App Group (`store`), or a test's capture.
  @ObservationIgnored package var transport: (KeyboardCommand) -> Void
  /// The `at` of a notice the keyboard already let go of: a re-read of the
  /// same snapshot cannot replay it.
  @ObservationIgnored package var dismissedNoticeAt: Date?

  /// The host's text field. Tests hand in a fake in place of a controller.
  package var proxy: (any UITextDocumentProxy)? { proxyOverride ?? controller?.textDocumentProxy }
  @ObservationIgnored package var proxyOverride: (any UITextDocumentProxy)?

  /// Whether the phase leaves nothing in flight — the moments the gate has to
  /// be reset, since a dictation can end with no finger event to close it.
  package var isSettled: Bool { localRecording == nil && snapshot.state.isSettled }

  /// The gate's clock: seconds since this model was made, on the same clock
  /// the handshake's stamps use, so a hold is one length to both.
  package var elapsed: Duration { .seconds(now().timeIntervalSince(clockStart)) }

  /// Every other property has its resting value, and the controller wires the rest.
  package init(store: SharedStore) {
    self.store = store
    transport = { command in
      store.write(command, forKey: BlurtShared.Key.command)
      store.post(BlurtShared.Signal.command)
    }
  }

  package func contextChanged() {
    if let lastDictation, !lastDictation.matches(proxy) { self.lastDictation = nil }
    suggestions.invalidateIfMoved(in: proxy)
  }

  package func resetEditing() {
    lastDictation = nil
    suggestions.reset()
  }

  deinit {
    heartbeat?.cancel()
    leaving?.cancel()
    noticeDwell?.cancel()
    noticeClock?.cancel()
    ticks.forEach { $0.cancel() }
  }
}
