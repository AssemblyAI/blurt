import CoreFoundation
import Synchronization

/// A Darwin-notification subscription that lives as long as this object does.
///
/// The handler runs on whichever thread the system delivers on and is
/// `@Sendable` for that reason; hop to the main actor inside it when the work
/// is UI. A class rather than a token so `deinit` can deregister — a listener
/// left behind outlives its owner, since the system holds the callback. Made
/// through `SharedStore.observe`, which names it under the store's prefix.
///
/// Handlers live in a lock-protected registry keyed by an integer token rather
/// than passing `self` unretained to `CFNotificationCenter`: a concurrent
/// notification firing while `deinit` runs then observes a removed token and
/// safely no-ops instead of touching a deallocating instance.
package nonisolated final class DarwinObserver: Sendable {
  private struct Registry {
    var nextID = 1
    var handlers: [Int: @Sendable () -> Void] = [:]
  }

  private static let registry = Mutex(Registry())

  private let name: String
  private let token: Int

  package init(name: String, handler: @escaping @Sendable () -> Void) {
    self.name = name
    let id = Self.registry.withLock { state in
      let assigned = state.nextID
      state.nextID &+= 1
      if state.nextID == 0 { state.nextID = 1 }
      state.handlers[assigned] = handler
      return assigned
    }
    self.token = id
    let observer = unsafe UnsafeRawPointer(bitPattern: id)
    unsafe CFNotificationCenterAddObserver(
      CFNotificationCenterGetDarwinNotifyCenter(),
      observer,
      darwinObserverCallback,
      name as CFString,
      nil,
      .deliverImmediately
    )
  }

  static func deliver(tokenID: Int) {
    let callback = Self.registry.withLock { $0.handlers[tokenID] }
    callback?()
  }

  deinit {
    _ = Self.registry.withLock { $0.handlers.removeValue(forKey: token) }
    unsafe CFNotificationCenterRemoveObserver(
      CFNotificationCenterGetDarwinNotifyCenter(),
      UnsafeRawPointer(bitPattern: token),
      CFNotificationName(name as CFString),
      nil
    )
  }
}

nonisolated private func darwinObserverCallback(
  _: CFNotificationCenter?,
  pointer: UnsafeMutableRawPointer?,
  _: CFNotificationName?,
  _: UnsafeRawPointer?,
  _: CFDictionary?
) {
  guard let target = unsafe pointer else {
    return
  }
  DarwinObserver.deliver(tokenID: Int(bitPattern: target))
}
