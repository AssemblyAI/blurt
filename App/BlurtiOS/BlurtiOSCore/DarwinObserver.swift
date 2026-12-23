import CoreFoundation

/// A Darwin-notification subscription that lives as long as this object does.
///
/// The handler runs on whichever thread the system delivers on and is
/// `@Sendable` for that reason; hop to the main actor inside it when the work
/// is UI. A class rather than a token so `deinit` can deregister — a listener
/// left behind outlives its owner, since the system holds the callback. Made
/// through `SharedStore.observe`, which names it under the store's prefix.
package nonisolated final class DarwinObserver: Sendable {
  private let name: String
  private let handler: @Sendable () -> Void

  package init(name: String, handler: @escaping @Sendable () -> Void) {
    self.name = name
    self.handler = handler
    let observer = unsafe Unmanaged.passUnretained(self).toOpaque()
    unsafe CFNotificationCenterAddObserver(
      CFNotificationCenterGetDarwinNotifyCenter(),
      observer,
      { _, pointer, _, _, _ in
        guard let target = unsafe pointer else {
          return
        }
        unsafe Unmanaged<DarwinObserver>.fromOpaque(target).takeUnretainedValue().handler()
      },
      name as CFString,
      nil,
      .deliverImmediately
    )
  }

  deinit {
    unsafe CFNotificationCenterRemoveObserver(
      CFNotificationCenterGetDarwinNotifyCenter(),
      Unmanaged.passUnretained(self).toOpaque(),
      CFNotificationName(name as CFString),
      nil
    )
  }
}
