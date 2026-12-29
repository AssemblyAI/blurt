import BlurtAssemblyAI
import BlurtDesign
import BlurtEngine
import BlurtiOSCore
import SwiftUI

@main
struct BlurtiOSApp: App {
  private static var isTestHost: Bool {
    ProcessInfo.processInfo.environment["XCTestConfigurationFilePath"] != nil
  }

  /// `-BlurtNoKey`: a fresh install's view of the key, in memory, so the
  /// first-run screen can be screenshotted without touching the Keychain's;
  /// debug builds only.
  private static var isKeyless: Bool {
    #if DEBUG
      CommandLine.arguments.contains("-BlurtNoKey")
    #else
      false
    #endif
  }

  /// `-BlurtUITestKey`: a set-up install's view of the key, in memory, so a
  /// simulator run reaches the tabs without a real key in its Keychain; debug
  /// builds only. The key is a placeholder: nothing real is sent with it.
  private static var isUITestKeyed: Bool {
    #if DEBUG
      CommandLine.arguments.contains("-BlurtUITestKey")
    #else
      false
    #endif
  }

  @State private var coordinator: DictationCoordinator
  /// The styles' names out to the keyboard, and its pick back (`StyleSync`).
  @State private var styles: StyleMenuPublisher

  var body: some Scene {
    WindowGroup {
      content.tint(BlurtBrand.accent)
    }
  }

  @ViewBuilder private var content: some View {
    if Self.isTestHost {
      // Unit tests host in this app without touching its UI; skipping RootView
      // keeps test-host launch fast and avoids cold-simulator startup timeouts.
      Color.clear
    } else {
      #if DEBUG
        if let probe = KeyboardProbeView.parse(CommandLine.arguments) {
          probe.task {
            coordinator.publishKeyboardAccess()
            await start()
          }
        } else if CommandLine.arguments.contains("-BlurtSettings") {
          // The settings sheet as the root, for a screenshot without a tap.
          SettingsView(coordinator: coordinator)
        } else if CommandLine.arguments.contains("-BlurtImportTerms") {
          // A shared key-term list as it opens, for a screenshot without a
          // round trip through Messages.
          ImportTermsView(
            pack: TermPack(name: "Design team", from: "Alex", terms: ["Blurt", "AssemblyAI", "Figma", "Kubernetes"]),
            store: coordinator.store
          )
        } else {
          home
        }
      #else
        home
      #endif
    }
  }

  private var home: some View {
    RootView(coordinator: coordinator)
      .defaultAppStorage(coordinator.defaults)
      .task { await start() }
  }

  /// The composition root, and the first thing that runs: the engine's identity
  /// has to be set before any engine type is touched (`HostIdentity.configure`
  /// documents why), and the coordinator below touches the Keychain in its
  /// initializer. The identity is the iPhone app's own — its Keychain item is
  /// separate from the Mac app's by construction, since Keychains are per
  /// device, but naming it separately keeps the two builds' data apart the day
  /// they share an iCloud Keychain. The defaults prefix stays `Blurt` so the
  /// engine's stores read and write the same keys they do on the Mac. The log
  /// subsystem is the iPhone app's bundle identifier.
  init() {
    HostIdentity.configure(
      HostIdentity(
        productName: "Blurt",
        subsystem: BlurtShared.logSubsystem,
        keychainService: "blurt-ios",
        defaultsPrefix: "Blurt",
        logDirectoryName: "Blurt",
        // Styles live in a scrolling list here, not the Mac's five-button
        // switcher, so the phone allows far more than its four.
        styleProfileLimit: 100
      )
    )
    #if DEBUG
      // `BLURT_DEBUG_API_KEY` (through simctl as `SIMCTL_CHILD_BLURT_DEBUG_API_KEY`)
      // puts a key in a simulator's Keychain without typing it, so a fresh
      // simulator can set up keyboard dictation without a real key.
      if let key = ProcessInfo.processInfo.environment["BLURT_DEBUG_API_KEY"], !key.isEmpty, !Self.isTestHost {
        _ = APIKeyStore.save(key)
      }
    #endif
    // The App Group, handed to everything that reads or writes it from here
    // (`SharedStore`). The unit tests are hosted by this app: they get a
    // coordinator that touches neither the Keychain nor the App Group (the
    // Mac's UITestSupport does the same for its harness) — a scratch suite of
    // its own, as every test builds — and `start()` below never runs.
    let store: SharedStore = Self.isTestHost ? .scratch("test-host") : .live
    let initialCoordinator: DictationCoordinator
    if Self.isTestHost {
      initialCoordinator = DictationCoordinator(
        store: store, defaults: .standard, apiKey: APIKeyModel(keyStore: Self.inMemoryKeyStore())
      )
    } else {
      let inMemory = Self.isKeyless || Self.isUITestKeyed
      // The first-run probe can connect without a network request
      // or changing the install's consent and setup choices.
      let defaults = Self.isKeyless ? SharedStore.scratch("onboarding").defaults : UserDefaults.standard
      let apiKey =
        inMemory
        ? APIKeyModel(keyStore: Self.inMemoryKeyStore()) { $0 == "uitest-key" ? .valid : .invalid }
        : APIKeyModel()
      let account = AssemblyAIAccount(
        infoDictionary: Bundle.main.infoDictionary ?? [:], apiKey: apiKey, store: inMemory ? .inMemory() : .production
      )
      initialCoordinator = DictationCoordinator(
        store: store,
        defaults: defaults,
        apiKey: apiKey,
        history: inMemory ? nil : TranscriptStore(),
        sharesKeyboardAccess: !inMemory,
        account: account
      )
    }
    #if DEBUG
      KeyboardRegistration.reportIfRequested(initialCoordinator.keyboardSetup)
    #endif
    _coordinator = State(initialValue: initialCoordinator)
    _styles = State(initialValue: StyleMenuPublisher(store: store, defaults: .standard))
  }

  /// The in-memory store the test host, `-BlurtNoKey` and `-BlurtUITestKey`
  /// read, holding a placeholder key only under `-BlurtUITestKey`.
  private static func inMemoryKeyStore() -> InMemoryAPIKeyStore {
    let store = InMemoryAPIKeyStore()
    if isUITestKeyed { store.save("uitest-key") }
    return store
  }

  private func start() async {
    guard !Self.isTestHost else {
      return
    }
    styles.start()
    await coordinator.start()
  }
}
