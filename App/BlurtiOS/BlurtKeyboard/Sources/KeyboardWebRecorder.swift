import BlurtEngine
import BlurtiOSCore
import WebKit

/// Owned by one press. Only a live, visible keyboard can host this
/// nonpersistent document. The native listening panel owns all controls.
final class KeyboardWebRecorder: NSObject, KeyboardRecorder, WKScriptMessageHandler, WKUIDelegate, WKNavigationDelegate
{
  private let soundPack: SoundPack
  private var recording = false
  private weak var controller: UIInputViewController?
  private var page: WKWebView?
  private var receive: (@MainActor (Data, Double) -> Void)?
  private var failure: (@MainActor () -> Void)?

  init(controller: UIInputViewController, soundPack: SoundPack) {
    self.soundPack = soundPack
    self.controller = controller
  }

  func start(_ receive: @escaping @MainActor (Data, Double) -> Void, failed: @escaping @MainActor () -> Void) {
    guard let controller, controller.hasFullAccess, controller.view.window != nil,
      let origin = URL(string: "https://\(KeyboardCapturePage.host)/")
    else {
      failed()
      return
    }
    self.receive = receive
    failure = failed
    let view = WKWebView.recordingPage(capture: self)
    page = view
    view.uiDelegate = self
    view.navigationDelegate = self
    controller.view.insertSubview(view, at: 0)
    view.loadHTMLString(KeyboardCapturePage.html, baseURL: origin)
  }

  func webView(
    _ webView: WKWebView,
    requestMediaCapturePermissionFor origin: WKSecurityOrigin,
    initiatedByFrame frame: WKFrameInfo,
    type: WKMediaCaptureType,
    decisionHandler: @escaping @MainActor (WKPermissionDecision) -> Void
  ) {
    let allowed =
      webView === page && webView.window != nil && controller?.hasFullAccess == true
      && frame.isMainFrame && type == .microphone && origin.protocol == "https"
      && origin.host == KeyboardCapturePage.host
    Task { [weak self, weak webView] in
      let visible = webView?.window != nil && webView === self?.page
      decisionHandler(allowed && visible ? .grant : .deny)
    }
  }

  func userContentController(_: WKUserContentController, didReceive message: WKScriptMessage) {
    guard let page, message.webView === page, message.frameInfo.isMainFrame else {
      return
    }
    guard controller?.hasFullAccess == true, page.window != nil,
      let packet = message.body as? [String: Any], let level = packet["level"] as? Double,
      let encoded = packet["pcm"] as? String, let bytes = Data(base64Encoded: encoded), bytes.count == 2_048
    else {
      failure?()
      return
    }
    if !recording {
      recording = true
      page.requestScreenWakeLock()
      playStart(in: page)
    }
    receive?(bytes, level)
  }

  /// A separate player can interrupt the WebKit microphone on iPhone.
  /// Play the selected bundle asset on the capture graph after the first frame.
  private func playStart(in view: WKWebView) {
    guard let data = cue(soundPack.startFileName) else {
      return
    }
    view.callAsyncJavaScript(
      "await window.chime(data)",
      arguments: ["data": data],
      in: nil,
      in: .page,
      completionHandler: nil
    )
  }

  private func cue(_ name: String?) -> String? {
    guard let name, let url = Bundle.main.url(forResource: name, withExtension: "m4a") else {
      return nil
    }
    return try? Data(contentsOf: url).base64EncodedString()
  }

  func webViewWebContentProcessDidTerminate(_ webView: WKWebView) {
    if webView === page { failure?() }
  }

  func stop() {
    guard let view = page else {
      return
    }
    page = nil
    receive = nil
    failure = nil
    view.configuration.userContentController.removeScriptMessageHandler(forName: "capture")
    view.uiDelegate = nil
    view.navigationDelegate = nil
    guard recording, let data = cue(soundPack.stopFileName) else {
      view.evaluateJavaScript("window.finish?.()", completionHandler: nil)
      view.removeFromSuperview()
      return
    }
    // Finish disconnects and mutes input immediately. Keep the output graph
    // attached through the chime without making the upload wait for playback.
    let timeout = Task { [weak view] in
      // An interrupted WebKit process may never deliver the playback callback.
      try? await Task.sleep(for: .seconds(2))
      if !Task.isCancelled { view?.removeFromSuperview() }
    }
    view.callAsyncJavaScript(
      "await window.finish?.(data)",
      arguments: ["data": data],
      in: nil,
      in: .page
    ) { [weak view] _ in
      timeout.cancel()
      view?.removeFromSuperview()
    }
  }
}

/// A fresh, nonpersistent page for one recording. Only the standalone
/// recorder installs a microphone delegate and a message handler.
extension WKWebView {
  static func recordingPage(capture: (any WKScriptMessageHandler)? = nil) -> WKWebView {
    let configuration = WKWebViewConfiguration()
    configuration.websiteDataStore = .nonPersistent()
    configuration.allowsInlineMediaPlayback = true
    configuration.mediaTypesRequiringUserActionForPlayback = []
    if let capture { configuration.userContentController.add(capture, name: "capture") }
    let view = WKWebView(frame: CGRect(x: 0, y: 0, width: 1, height: 1), configuration: configuration)
    view.isOpaque = false
    view.isUserInteractionEnabled = false
    view.accessibilityElementsHidden = true
    return view
  }

  func requestScreenWakeLock() {
    callAsyncJavaScript("await window.keepAwake()", in: nil, in: .page, completionHandler: nil)
  }
}
