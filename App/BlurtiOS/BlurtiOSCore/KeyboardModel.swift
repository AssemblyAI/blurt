package import BlurtEngine
package import Foundation
import Observation
package import UIKit

/// One keyboard controller owns its recording, prompt context and undo state.
@MainActor
@Observable
package final class KeyboardModel {
  struct PendingDelivery {
    let outcome: KeyboardRecording.Outcome
    let document: UUID
    let take: KeyboardTake
    var task: Task<Void, Never>?
  }

  package static let lexiconRefreshInterval: TimeInterval = 60 * 60
  package let store: SharedStore
  var recording: KeyboardRecording?
  @ObservationIgnored var take: KeyboardTake?
  /// In-flight recordings cut off by a lock, shared across keyboard controller
  /// instances in the extension so Cancel and Checkmark can coordinate with them.
  @ObservationIgnored let leftRecordings: LeftRecordingRegistry
  /// Active while awaiting an in-flight earlier part before delivering a
  /// finished resumed take. Observed so `voiceState` stays `.processing`.
  var pendingDelivery: PendingDelivery?
  private(set) var localError: String?
  var keyboardReady = false
  package internal(set) var hasFullAccess = false
  package private(set) var isOnScreen = false
  package private(set) var isReturnKeyEnabled = true
  var lastDictation: DictationEdit?
  package let suggestions = KeyboardSuggestions()
  package var styleMenu: StyleMenu?
  var stylePickerOpen = false

  @ObservationIgnored var recent = RecentDictations()
  @ObservationIgnored package var saveKeyboardResult: ((KeyboardResult) -> Bool)?
  @ObservationIgnored package var queuedKeyboardResult: ((UUID) -> KeyboardResult?)?
  @ObservationIgnored package var discardKeyboardResult: ((UUID) -> Void)?
  @ObservationIgnored package var makeRecorder: (() -> (any KeyboardRecorder)?)?
  @ObservationIgnored package var makeTranscriber: (() -> (any TranscriberProtocol)?)?
  @ObservationIgnored package weak var controller: UIInputViewController?
  @ObservationIgnored private var styleObserver: DarwinObserver?
  @ObservationIgnored var proxyOverride: (any UITextDocumentProxy)?

  package var proxy: (any UITextDocumentProxy)? { proxyOverride ?? controller?.textDocumentProxy }
  var isSettled: Bool { recording == nil && pendingDelivery == nil }

  package init(store: SharedStore, leftRecordings: LeftRecordingRegistry = LeftRecordingRegistry()) {
    self.store = store
    self.leftRecordings = leftRecordings
  }

  package func attach(to controller: UIInputViewController) {
    self.controller = controller
    styleObserver = store.observe(BlurtShared.Signal.styles) { [weak self] in
      Task { @MainActor in self?.readStyleMenu() }
    }
  }

  package func detach() {
    disappeared()
    styleObserver = nil
    controller = nil
  }

  package func appeared() {
    isOnScreen = true
    setLocalError(nil)
    hasFullAccess = controller?.hasFullAccess ?? hasFullAccess
    stylePickerOpen = false
    readStyleMenu()
    refreshKeyboardAccess()
    if !hasFullAccess {
      cancel()
    }
    suggestions.prepare(store: hasFullAccess ? store : nil)
    KeyboardLexicon.request(from: controller, store: hasFullAccess ? store : nil, into: suggestions)
  }

  package func disappeared() {
    isOnScreen = false
    stylePickerOpen = false
    hostLeaving()
  }

  /// A host may resign active without dismissing the keyboard. Mark it
  /// off-screen so returning to the host runs `appeared()` to refresh setup,
  /// Full Access, credentials and styles.
  package func hostLeaving() {
    isOnScreen = false
    leave()
    resetEditing()
    recent = RecentDictations()
  }

  func setLocalError(_ message: String?) {
    localError = message
  }

  package func contextChanged() {
    if let proxy { refreshReturnKey(in: proxy) }
    if let lastDictation, !lastDictation.matches(proxy) { self.lastDictation = nil }
    suggestions.invalidateIfMoved(in: proxy)
    if isOnScreen, isSettled, lastDictation == nil, statusLine == nil, let proxy {
      suggestions.offerNextWords(in: proxy)
    }
  }

  /// The host can require text even for a Go or Send key. Its cursor context
  /// can be truncated, so ask about the whole field only when requested.
  @discardableResult
  package func refreshReturnKey(in proxy: any UITextDocumentProxy) -> Bool {
    let enabled = proxy.enablesReturnKeyAutomatically != true || proxy.hasText
    if isReturnKeyEnabled != enabled { isReturnKeyEnabled = enabled }
    return enabled
  }

  package func resetEditing() {
    lastDictation = nil
    suggestions.reset()
  }
}
