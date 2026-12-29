import BlurtEngine
import Foundation
import UIKit
import WebKit

/// Keeps one nonpersistent, network-disabled WebKit capture document warm while
/// the keyboard is visible so mic taps skip WebContent process cold-start.
/// The page leaves the microphone and audio context untouched until `startSession`.
final class KeyboardWebHost: NSObject, WKUIDelegate, WKNavigationDelegate {
  private final class ScriptProxy: NSObject, WKScriptMessageHandler {
    weak var host: KeyboardWebHost?

    func userContentController(_: WKUserContentController, didReceive message: WKScriptMessage) {
      host?.didReceive(message)
    }
  }

  private struct Session {
    let id: UUID
    let token: Int
    let soundPack: SoundPack
    var recording = false
    var pendingStart = false
    let receive: @MainActor (Data, Double) -> Void
    let failure: @MainActor () -> Void
  }

  weak var controller: UIInputViewController?
  private var page: WKWebView?
  private var loaded = false
  private var activeSession: Session?
  private var nextToken = 0
  private var cueCache: [String: String] = [:]
  private var warmSoundPack: SoundPack?
  private var preloadedPack: SoundPack?
  private let audioHandoff = KeyboardAudioHandoff()

  func warmUp(soundPack: SoundPack) {
    warmSoundPack = soundPack
    _ = cue(soundPack.startFileName)
    _ = cue(soundPack.stopFileName)
    guard let view = ensurePage(), loaded else {
      return
    }
    preloadCuesIfNeeded(in: view, soundPack: soundPack)
  }

  func startSession(
    id: UUID,
    soundPack: SoundPack,
    receive: @escaping @MainActor (Data, Double) -> Void,
    failed: @escaping @MainActor () -> Void
  ) {
    guard let view = ensurePage() else {
      failed()
      return
    }
    nextToken += 1
    var session = Session(id: id, token: nextToken, soundPack: soundPack, receive: receive, failure: failed)
    if loaded {
      activeSession = session
      prepareAndBeginCapture(in: view, session: session)
    } else {
      session.pendingStart = true
      activeSession = session
    }
  }

  func stopSession(id: UUID) {
    guard let session = activeSession, session.id == id else {
      return
    }
    activeSession = nil
    guard let view = page, loaded else {
      audioHandoff.resumeOtherAudioIfNeeded()
      return
    }
    let stopCue: Any =
      if !session.recording {
        NSNull()
      } else if preloadedPack == session.soundPack {
        session.soundPack.stopFileName != nil
      } else {
        cue(session.soundPack.stopFileName) ?? NSNull()
      }
    view.callAsyncJavaScript(
      "await window.finish?.(data)",
      arguments: ["data": stopCue],
      in: nil,
      in: .page
    ) { [weak self, weak view] _ in
      guard let self, activeSession == nil else {
        return
      }
      guard let view, page === view else {
        audioHandoff.resumeOtherAudioIfNeeded()
        return
      }
      view.setMicrophoneCaptureState(.none) { [weak self] in
        guard let self, activeSession == nil else {
          return
        }
        audioHandoff.resumeOtherAudioIfNeeded()
      }
    }
  }

  func tearDown() {
    activeSession = nil
    loaded = false
    preloadedPack = nil
    guard let view = page else {
      audioHandoff.resumeOtherAudioIfNeeded()
      return
    }
    page = nil
    view.configuration.userContentController.removeScriptMessageHandler(forName: "capture")
    view.uiDelegate = nil
    view.navigationDelegate = nil
    view.evaluateJavaScript("window.finish?.()", completionHandler: nil)
    let handoff = audioHandoff
    view.setMicrophoneCaptureState(.none) {
      handoff.resumeOtherAudioIfNeeded()
    }
    view.removeFromSuperview()
  }

  func webView(_ webView: WKWebView, didFinish _: WKNavigation?) {
    guard webView === page else {
      return
    }
    loaded = true
    if var session = activeSession, session.pendingStart {
      session.pendingStart = false
      activeSession = session
      prepareAndBeginCapture(in: webView, session: session)
    } else if let pack = warmSoundPack {
      preloadCuesIfNeeded(in: webView, soundPack: pack)
    }
  }

  func webView(_ webView: WKWebView, didFail _: WKNavigation?, withError _: any Error) {
    handlePageFailure(webView)
  }

  func webView(_ webView: WKWebView, didFailProvisionalNavigation _: WKNavigation?, withError _: any Error) {
    handlePageFailure(webView)
  }

  func webView(
    _ webView: WKWebView,
    requestMediaCapturePermissionFor origin: WKSecurityOrigin,
    initiatedByFrame frame: WKFrameInfo,
    type: WKMediaCaptureType,
    // swiftlint:disable:next unneeded_escaping - WKUIDelegate requires @escaping on decisionHandler.
    decisionHandler: @escaping @MainActor (WKPermissionDecision) -> Void
  ) {
    let allowed =
      webView === page && webView.window != nil && controller?.hasFullAccess == true
      && activeSession != nil && frame.isMainFrame && type == .microphone
      && origin.protocol == "https" && origin.host == KeyboardCapturePage.host
    decisionHandler(allowed ? .grant : .deny)
  }

  func webViewWebContentProcessDidTerminate(_ webView: WKWebView) {
    handlePageFailure(webView)
  }
}

extension KeyboardWebHost {
  private func ensurePage() -> WKWebView? {
    guard let controller, controller.hasFullAccess, controller.view.window != nil else {
      return nil
    }
    if let page, page.window != nil {
      return page
    }
    tearDown()
    guard let origin = URL(string: "https://\(KeyboardCapturePage.host)/") else {
      return nil
    }
    let proxy = ScriptProxy()
    proxy.host = self
    let configuration = WKWebViewConfiguration()
    configuration.websiteDataStore = .nonPersistent()
    configuration.allowsInlineMediaPlayback = true
    configuration.mediaTypesRequiringUserActionForPlayback = []
    configuration.userContentController.add(proxy, name: "capture")
    let view = WKWebView(frame: CGRect(x: 0, y: 0, width: 1, height: 1), configuration: configuration)
    page = view
    loaded = false
    view.uiDelegate = self
    view.navigationDelegate = self
    view.isOpaque = false
    view.isUserInteractionEnabled = false
    view.accessibilityElementsHidden = true
    controller.view.insertSubview(view, at: 0)
    view.loadHTMLString(KeyboardCapturePage.html, baseURL: origin)
    return view
  }

  private func preloadCuesIfNeeded(in view: WKWebView, soundPack: SoundPack) {
    guard preloadedPack != soundPack else {
      return
    }
    preloadedPack = soundPack
    let startCue: Any = cue(soundPack.startFileName) ?? NSNull()
    let stopCue: Any = cue(soundPack.stopFileName) ?? NSNull()
    view.callAsyncJavaScript(
      "window.preloadCues?.(startCue, stopCue)",
      arguments: ["startCue": startCue, "stopCue": stopCue],
      in: nil,
      in: .page,
      completionHandler: nil
    )
  }

  private func prepareAndBeginCapture(in view: WKWebView, session: Session) {
    let sessionID = session.id
    audioHandoff.prepareForCapture { [weak self, weak view] in
      Task { @MainActor [weak self, weak view] in
        guard let self, let view, page === view, let current = activeSession, current.id == sessionID else {
          return
        }
        beginCapture(in: view, session: current)
      }
    }
  }

  private func beginCapture(in view: WKWebView, session: Session) {
    let sessionID = session.id
    let script: String
    let arguments: [String: Any]
    if preloadedPack == session.soundPack {
      script = "window.begin(undefined, undefined, token)"
      arguments = ["token": session.token]
    } else {
      preloadedPack = session.soundPack
      script = "window.preloadCues?.(startCue, stopCue); window.begin(undefined, undefined, token)"
      arguments = [
        "startCue": cue(session.soundPack.startFileName) ?? NSNull(),
        "stopCue": cue(session.soundPack.stopFileName) ?? NSNull(),
        "token": session.token,
      ]
    }
    view.callAsyncJavaScript(
      script,
      arguments: arguments,
      in: nil,
      in: .page
    ) { [weak self] result in
      if case .failure = result {
        self?.failSession(id: sessionID)
      }
    }
  }

  private func didReceive(_ message: WKScriptMessage) {
    guard let page, message.webView === page, message.frameInfo.isMainFrame, var session = activeSession else {
      return
    }
    guard let packet = message.body as? [String: Any], let token = packet["token"] as? Int else {
      failSession(id: session.id)
      return
    }
    // Ignore stale audio or failures from a previous rapid dictation press.
    guard token == session.token else {
      return
    }
    guard controller?.hasFullAccess == true, page.window != nil,
      let level = packet["level"] as? Double, level.isFinite,
      let encoded = packet["pcm"] as? String, let bytes = Data(base64Encoded: encoded),
      KeyboardCapturePage.validPacketByteCounts.contains(bytes.count)
    else {
      failSession(id: session.id)
      return
    }
    if !session.recording {
      session.recording = true
      activeSession = session
    }
    session.receive(bytes, min(1, max(0, level)))
  }

  private func failSession(id: UUID) {
    guard let session = activeSession, session.id == id else {
      return
    }
    session.failure()
  }

  private func handlePageFailure(_ webView: WKWebView) {
    guard webView === page else {
      return
    }
    let failure = activeSession?.failure
    tearDown()
    failure?()
  }

  private func cue(_ name: String?) -> String? {
    guard let name else {
      return nil
    }
    if let cached = cueCache[name] {
      return cached
    }
    guard let url = Bundle.main.url(forResource: name, withExtension: "m4a"),
      let encoded = try? Data(contentsOf: url).base64EncodedString()
    else {
      return nil
    }
    cueCache[name] = encoded
    return encoded
  }
}
