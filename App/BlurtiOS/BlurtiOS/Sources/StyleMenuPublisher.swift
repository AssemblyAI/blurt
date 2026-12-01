import BlurtiOSCore
import Foundation

/// The app's end of the keyboard's style picker (`StyleSync`): publishes the
/// styles' names to the App Group whenever the app's own defaults change — a
/// style added, renamed, deleted or picked on the home screen — and applies
/// a pick the keyboard signals. The coordinator also applies a pending pick
/// as a press arrives, so the pick and the press can't land in the wrong
/// order. Lives as long as the app.
@MainActor
final class StyleMenuPublisher {
  private let store: SharedStore
  private let defaults: UserDefaults
  /// The keyboard's signal and the defaults' change notification, held for
  /// as long as the app runs; empty until `start`.
  private var observers: [AnyObject] = []

  /// Publishes `defaults`' styles to `store`: the engine's defaults, where a
  /// press reads them (`.standard`), and the App Group's.
  init(store: SharedStore, defaults: UserDefaults) {
    self.store = store
    self.defaults = defaults
  }

  /// Once per launch: a pick made while the app was away is applied, and the
  /// menu published, before anything else can ask for either.
  func start() {
    guard observers.isEmpty else {
      return
    }
    let choice = store.observe(BlurtShared.Signal.styleChoice) { [weak self] in
      Task { @MainActor in self?.applyChoice() }
    }
    let changes = NotificationCenter.default.addObserver(
      forName: UserDefaults.didChangeNotification,
      object: defaults,
      queue: nil
    ) { [weak self] _ in
      Task { @MainActor in self?.publish() }
    }
    observers = [choice, changes]
    applyChoice()
    publish()
  }

  private func applyChoice() {
    StyleSync.applyChoice(from: store, to: defaults)
  }

  private func publish() {
    StyleSync.publish(from: defaults, to: store)
  }
}
