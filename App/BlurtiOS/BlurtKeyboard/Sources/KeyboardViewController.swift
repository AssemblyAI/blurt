import BlurtAssemblyAI
import BlurtDesign
import BlurtEngine
import BlurtiOSCore
import SwiftUI
import UIKit

/// The keyboard's entry point — what iOS instantiates when the user picks Blurt
/// from the globe key. Hosts `BlurtKeyboardView` over a self-sizing `BlurtInputView`
/// and forwards the lifecycle to `KeyboardModel` and `BlurtKeyboardEngine`.
final class KeyboardViewController: UIInputViewController {
  private static let hostReturningNotifications: [Notification.Name] = [
    .NSExtensionHostDidBecomeActive, .NSExtensionHostWillEnterForeground,
  ]

  private static var soundPack: SoundPack {
    SoundPackStore(catalog: .blurt, defaults: SharedStore.live.defaults).soundPack
  }

  private let field = KeyboardField()
  private let state = KeyboardState()
  private let model = BlurtiOSCore.KeyboardModel(store: .live, leftRecordings: .live)
  private let captureHost = KeyboardWebHost()
  private lazy var engine = BlurtKeyboardEngine(state: state, model: model, field: field)
  private var hostingController: UIHostingController<BlurtKeyboardView>?
  private var heightConstraint: NSLayoutConstraint?
  private var cachedAccess: KeyboardAccess?
  private var hostActive = true
  private var hostObservers: [any NSObjectProtocol] = []
  private var lastLayoutSize: CGSize = .zero
  private var lastDivisionWidth: CGFloat = 0
  private var lastNetworkWarmUp: ContinuousClock.Instant?
  private var networkWarmUpTask: Task<Void, Never>?

  override func viewDidLoad() {
    super.viewDidLoad()
    BlurtShared.configureHostIdentity()
    view.isOpaque = false
    view.backgroundColor = .clear
    let audioView = BlurtInputView(frame: .zero)
    audioView.isUserInteractionEnabled = false
    audioView.backgroundColor = .clear
    view.addSubview(audioView)
    engine.controller = self
    captureHost.controller = self
    model.saveKeyboardResult = { $0.enqueue() }
    model.queuedKeyboardResult = { KeyboardResult.queued($0) }
    model.discardKeyboardResult = { KeyboardResult.discard($0) }
    model.makeRecorder = { [weak self] in
      guard let self else {
        return nil
      }
      return KeyboardWebRecorder(host: captureHost, soundPack: Self.soundPack)
    }
    model.makeTranscriber = { [weak self] in
      guard let access = self?.currentAccess() else {
        return nil
      }
      return AssemblyAITranscriber(apiKeyProvider: { access.key }, baseURL: { access.origin })
    }
    model.attach(to: self)
    installKeyboardView()
    registerForTraitChanges(
      [UITraitHorizontalSizeClass.self, UITraitVerticalSizeClass.self, UITraitUserInterfaceStyle.self]
    ) { (self: Self, _) in
      self.syncEnvironment()
      self.view.setNeedsLayout()
    }
    installHostObservers()
  }

  override func viewWillAppear(_ animated: Bool) {
    super.viewWillAppear(animated)
    // Set this on each appearance. In viewDidLoad alone, iOS 26.5 still shows its mic.
    hasDictationKey = true
    state.syncSplitPreference(store: model.store)
    syncEnvironment()
    modelAppeared()
    hostingController?.view.invalidateIntrinsicContentSize()
  }

  /// The host's traits and text are resolved by now where they may not have
  /// been in `viewWillAppear`.
  override func viewIsAppearing(_ animated: Bool) {
    super.viewIsAppearing(animated)
    syncEnvironment()
    refreshField(appearing: true)
    engine.feedback.prepare()
    warmUpIfReady()
  }

  override func viewDidAppear(_ animated: Bool) {
    super.viewDidAppear(animated)
    restoreAppearance()
  }

  override func viewWillLayoutSubviews() {
    super.viewWillLayoutSubviews()
    let size = view.bounds.size
    let division = divisionRegionWidth()
    guard size != lastLayoutSize || division != lastDivisionWidth else {
      return
    }
    lastLayoutSize = size
    lastDivisionWidth = division
    syncEnvironment()
  }

  override func viewWillDisappear(_ animated: Bool) {
    super.viewWillDisappear(animated)
    engine.resetGestures()
    model.leave()
    transitionCoordinator?.animate(alongsideTransition: nil) { [weak self] context in
      if context.isCancelled {
        self?.restoreAppearance()
      }
    }
  }

  override func viewDidDisappear(_ animated: Bool) {
    super.viewDidDisappear(animated)
    engine.resetGestures()
    model.disappeared()
    releaseResources()
  }

  override func viewWillTransition(to size: CGSize, with coordinator: any UIViewControllerTransitionCoordinator) {
    super.viewWillTransition(to: size, with: coordinator)
    coordinator.animate { _ in
      self.syncEnvironment()
      self.view.setNeedsLayout()
    } completion: { _ in
      self.syncEnvironment()
      self.view.setNeedsLayout()
    }
  }

  override func textDidChange(_ textInput: (any UITextInput)?) {
    super.textDidChange(textInput)
    syncEnvironment(refreshInputModeSwitchKey: false)
    refreshField()
    updateKeyboardHeight()
    if hostActive, view.window != nil {
      model.resumeDictation()
    }
  }

  override func selectionDidChange(_ textInput: (any UITextInput)?) {
    super.selectionDidChange(textInput)
    refreshField()
  }

  isolated deinit {
    for observer in hostObservers { NotificationCenter.default.removeObserver(observer) }
    engine.resetGestures()
    model.detach()
    networkWarmUpTask?.cancel()
    captureHost.tearDown()
  }
}

extension KeyboardViewController {
  private func installKeyboardView() {
    let root = BlurtKeyboardView(state: state, engine: engine, model: model, field: field)
    let hosting = UIHostingController(rootView: root)
    hosting.sizingOptions = .intrinsicContentSize
    hosting.view.isOpaque = false
    hosting.view.backgroundColor = .clear
    hosting.view.translatesAutoresizingMaskIntoConstraints = false
    addChild(hosting)
    view.addSubview(hosting.view)
    NSLayoutConstraint.activate([
      hosting.view.topAnchor.constraint(equalTo: view.topAnchor),
      hosting.view.leadingAnchor.constraint(equalTo: view.leadingAnchor),
      hosting.view.trailingAnchor.constraint(equalTo: view.trailingAnchor),
      hosting.view.bottomAnchor.constraint(equalTo: view.bottomAnchor),
    ])
    hosting.didMove(toParent: self)
    hostingController = hosting
  }

  private func installHostObservers() {
    let center = NotificationCenter.default
    let resignObserver = center.addObserver(
      forName: .NSExtensionHostWillResignActive, object: nil, queue: nil
    ) { [weak self] _ in
      Task { @MainActor in
        guard let self else {
          return
        }
        self.hostActive = false
        self.engine.resetGestures()
        // Resigning active can be transient (screen dim, Control Center, alerts).
        // Keep an active recording running instead of aborting it.
        guard !self.model.voiceState.isWorking else {
          return
        }
        self.model.hostLeaving()
        self.releaseResources()
      }
    }
    let backgroundObserver = center.addObserver(
      forName: .NSExtensionHostDidEnterBackground, object: nil, queue: nil
    ) { [weak self] _ in
      Task { @MainActor in
        guard let self else {
          return
        }
        self.hostActive = false
        self.engine.resetGestures()
        self.model.hostLeaving()
        self.releaseResources()
      }
    }
    hostObservers =
      [resignObserver, backgroundObserver]
      + Self.hostReturningNotifications.map { name in
        center.addObserver(forName: name, object: nil, queue: nil) { [weak self] _ in
          Task { @MainActor in
            guard let self else {
              return
            }
            self.hostActive = name == .NSExtensionHostDidBecomeActive
            guard self.view.window != nil else {
              return
            }
            self.restoreAppearance()
          }
        }
      }
  }

  private func restoreAppearance() {
    hasDictationKey = true
    state.syncSplitPreference(store: model.store)
    syncEnvironment()
    if !model.isOnScreen {
      modelAppeared()
    }
    refreshField(appearing: true)
    warmUpIfReady()
    if hostActive { model.resumeDictation() }
    hostingController?.view.invalidateIntrinsicContentSize()
    view.setNeedsLayout()
  }

  private func modelAppeared() {
    model.appeared()
    cachedAccess = model.voiceState.isReady ? KeyboardAccess.read() : nil
  }

  private func warmUpIfReady() {
    guard model.voiceState.isReady else {
      return
    }
    captureHost.warmUp(soundPack: Self.soundPack)
    warmUpNetworkIfNeeded()
  }

  /// Everything the keyboard holds only while it's on screen.
  private func releaseResources() {
    cachedAccess = nil
    networkWarmUpTask?.cancel()
    networkWarmUpTask = nil
    captureHost.tearDown()
  }

  private func syncEnvironment(refreshInputModeSwitchKey: Bool = true) {
    let screenSize = view.window?.windowScene?.screen.bounds.size
    let viewWidth = view.bounds.width > 0 ? view.bounds.width : nil
    let needsGlobe = refreshInputModeSwitchKey && view.window != nil ? needsInputModeSwitchKey : state.needsGlobe
    state.updateEnvironment(
      KeyboardState.Environment(
        idiom: traitCollection.userInterfaceIdiom,
        screenSize: screenSize,
        viewWidth: viewWidth,
        needsInputModeSwitchKey: needsGlobe,
        divisionWidth: divisionRegionWidth(),
        verticalSizeClass: traitCollection.verticalSizeClass
      )
    )
    updateKeyboardHeight()
  }

  private func updateKeyboardHeight() {
    let showsDigitPad = KeyboardLayoutSpec.openingPage(for: field.type) == .numberPad && !model.voiceState.isWorking
    let target = state.layout().keyboardHeight(
      showsDigitPad: showsDigitPad,
      voicebarHeight: DesignTokens.Metrics.voicebarHeight,
      topMargin: DesignTokens.Metrics.marginVertical
    )
    if let heightConstraint {
      if abs(heightConstraint.constant - target) > 0.5 {
        heightConstraint.constant = target
        hostingController?.view.invalidateIntrinsicContentSize()
        view.setNeedsLayout()
      }
    } else {
      let constraint = view.heightAnchor.constraint(equalToConstant: target)
      constraint.priority = UILayoutPriority(rawValue: UILayoutPriority.required.rawValue - 1)
      constraint.isActive = true
      heightConstraint = constraint
    }
  }

  private func divisionRegionWidth() -> CGFloat {
    #if compiler(>=6.4.4)
      if #available(iOS 27.1, *) {
        let regions = view.reservedRegions(kind: .division)
        // A vertical hinge/fold dividing the keyboard into left and right halves.
        let vertical = regions.filter { $0.isActive && $0.frame.height > $0.frame.width }
        return vertical.map(\.frame.width).max() ?? 0
      }
    #endif
    return 0
  }

  private func refreshField(appearing: Bool = false) {
    let previousType = field.type
    let changed = field.sync(textDocumentProxy, state: state, appearing: appearing)
    if changed {
      engine.resetGestures()
      if field.type != previousType {
        syncEnvironment()
        view.setNeedsLayout()
      }
    }
    model.updatePreviewField(field.document)
    if field.document == nil {
      model.resetEditing()
    } else {
      if changed { model.resetEditing() }
      engine.syncCaseForContextChange(force: appearing || changed)
      model.contextChanged()
    }
  }

  private func warmUpNetworkIfNeeded() {
    guard model.voiceState.isReady else {
      return
    }
    let now = ContinuousClock.now
    if let lastNetworkWarmUp, lastNetworkWarmUp.duration(to: now) < .seconds(30) {
      return
    }
    guard let access = currentAccess() else {
      return
    }
    lastNetworkWarmUp = now
    networkWarmUpTask?.cancel()
    let transcriber = AssemblyAITranscriber(apiKeyProvider: { access.key }, baseURL: { access.origin })
    networkWarmUpTask = Task.detached(priority: .utility) {
      await transcriber.warmUp()
    }
  }

  private func currentAccess() -> KeyboardAccess? {
    if let cachedAccess {
      return cachedAccess
    }
    let access = KeyboardAccess.read()
    cachedAccess = access
    return access
  }
}
