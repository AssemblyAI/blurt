import BlurtAssemblyAI
import BlurtEngine
import BlurtiOSCore
import KeyboardKit
import UIKit

#if DEBUG
  import KeyboardKitHostPlugin
#endif

/// The keyboard's entry point — what iOS instantiates when the user picks Blurt
/// from the globe key. KeyboardKit's controller draws Apple's keyboard
/// (`KeyboardView`) and owns the view, its height, its gestures and its
/// pages; this adds Blurt's own (`BlurtKeyboardView`, `BlurtActionHandler`)
/// and forwards the lifecycle to `KeyboardModel`, which does the talking to
/// the app. A dormant app can stay closed for explicit keyboard dictation.
final class KeyboardViewController: KeyboardInputViewController {
  private static let hostLeavingNotifications: [Notification.Name] = [
    .NSExtensionHostWillResignActive, .NSExtensionHostDidEnterBackground,
  ]

  private static var soundPack: SoundPack {
    SoundPackStore(catalog: .blurt, defaults: SharedStore.live.defaults).soundPack
  }
  private let cues = CuePair { KeyboardViewController.soundPack }

  #if DEBUG
    private var hostLookup: Task<Void, Never>?
  #endif

  private let model = BlurtiOSCore.KeyboardModel(store: .live)
  /// The host app leaving — resigning active, going to the background —
  /// with the keyboard still up: the field goes with it, so the model ends
  /// a dictation it owns (`KeyboardModel.hostLeaving`). Removed in `deinit`.
  private var hostObservers: [any NSObjectProtocol] = []

  override func viewDidLoad() {
    super.viewDidLoad()
    model.saveKeyboardResult = { $0.enqueue() }
    model.makeRecorder = { [weak self] in
      guard let self else {
        return nil
      }
      Task { [cues] in await cues.load() }
      return KeyboardWebRecorder(controller: self, cues: cues, startSound: Self.soundPack.startFileName)
    }
    model.makeTranscriber = {
      guard let access = KeyboardAccess.read() else {
        return nil
      }
      return AssemblyAITranscriber(apiKeyProvider: { access.key }, baseURL: { access.origin })
    }
    model.attach(to: self)
    hostObservers = Self.hostLeavingNotifications.map { name in
      NotificationCenter.default.addObserver(forName: name, object: nil, queue: nil) { [weak self] _ in
        Task { @MainActor in self?.model.hostLeaving() }
      }
    }
  }

  override func viewWillAppear(_ animated: Bool) {
    super.viewWillAppear(animated)
    model.appeared()
    #if DEBUG
      hostLookup?.cancel()
      guard hasFullAccess, model.hostBundleID == nil else {
        return
      }
      // iOS 26.4 removed the synchronous identifier. Resolve in parallel with
      // typing. Never delay Start or reuse an answer from another appearance.
      hostLookup = Task { [weak self] in
        guard let self else {
          return
        }
        let host = try? await pluginHostApplicationResolver(controller: self, pollingInterval: 0.08, timeout: 0.75)
        guard !Task.isCancelled, hasFullAccess else {
          return
        }
        model.hostBundleID = host
      }
    #endif
  }

  /// The host's traits and text are resolved by now where they may not have
  /// been in `viewWillAppear`. Never from a trait-change registration — that
  /// callback runs inside the host's layout pass, and a model change made
  /// there left the mic's drawing uncommitted in Messages (nothing drew,
  /// every time).
  override func viewIsAppearing(_ animated: Bool) {
    super.viewIsAppearing(animated)
    let context = state.keyboardContext
    context.keyboardType = KeyboardLayout.openingPage(for: context.keyboardType)
    model.contextChanged()
  }

  override func viewWillDisappear(_ animated: Bool) {
    super.viewWillDisappear(animated)
    #if DEBUG
      hostLookup?.cancel()
      hostLookup = nil
    #endif
    model.disappeared()
  }

  /// KeyboardKit's setup, with Blurt's action handler in place first, as its
  /// docs have it: the free core, no licence, English only (`KeyboardApp.blurt`).
  override func viewWillSetupKeyboardKit() {
    super.viewWillSetupKeyboardKit()
    let handler = BlurtActionHandler(controller: self)
    handler.model = model
    services.actionHandler = handler
    setupKeyboardKit(for: .blurt) { [weak self] _ in self?.configureState() }
  }

  /// Blurt uses UIKit for local suggestions. Only one service may replace a word.
  private func configureState() {
    state.emojiSettings.isEmojiSwitcherEnabled = false
    state.keyboardSettings.spacebarLongPressBehavior = .moveInputCursor
    state.autocompleteSettings.isAutocorrectEnabled = false
  }

  /// Not `super`: KeyboardKit says it costs extra draw passes. The model,
  /// never `self`, is captured — the builder outlives this controller's own
  /// references, and a captured self would leak it.
  override func viewWillSetupKeyboardView() {
    let keyboardModel = self.model
    setupKeyboardView { controller in
      BlurtKeyboardView(services: controller.services, context: controller.state.keyboardContext, model: keyboardModel)
    }
  }

  override func textDidChange(_ textInput: (any UITextInput)?) {
    super.textDidChange(textInput)
    model.contextChanged()
    applyTermCase()
  }

  /// The highlight moved without the text changing — a word selected, or the
  /// selection cleared: Add to Dictionary follows it (`KeyboardModel.selectedTerm`).
  override func selectionDidChange(_ textInput: (any UITextInput)?) {
    super.selectionDidChange(textInput)
    model.contextChanged()
  }

  /// While the term field is open, the case is the term's rule, not the
  /// host's sentence: KeyboardKit re-reads the host on every text change
  /// (the hardware-typing claim deletes back from it), and the term's rule
  /// must win.
  private func applyTermCase() {
    guard model.termDraft != nil else {
      return
    }
    state.keyboardContext.keyboardCase = model.termWantsUppercase ? .uppercased : .lowercased
  }

  /// iOS drops a keyboard's controller without a word once the host is done
  /// with it: the model's observers, heartbeat and ticks must not fire into
  /// a keyboard that is gone. A controller is released on the main thread,
  /// which is what lets the main-actor model be told from here.
  deinit {
    MainActor.assumeIsolated {
      for observer in hostObservers { NotificationCenter.default.removeObserver(observer) }
      model.detach()
    }
  }
}
