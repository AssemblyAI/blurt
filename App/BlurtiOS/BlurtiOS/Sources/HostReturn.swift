#if DEBUG
  import Foundation
  import ObjectiveC
#endif

/// The development build can exercise automatic handoff. Release uses
/// the system back link or a documented URL in ReturnToApp.
enum HostReturn {
  #if DEBUG
    // The C-convention signature needs the Objective-C type: a Swift `String` has no C representation.
    // swiftlint:disable:next legacy_objc_type
    private typealias Open = @convention(c) (NSObject, Selector, NSString) -> Bool

    private static let workspaceClassName = "LSApplicationWorkspace"
    private static let defaultWorkspace = NSSelectorFromString("defaultWorkspace")
    private static let openByBundleID = NSSelectorFromString("openApplicationWithBundleID:")

    /// Asks iOS to bring `bundleID` to the front; whether it agreed.
    static func open(bundleID: String) -> Bool {
      guard
        let workspaceClass = NSClassFromString(workspaceClassName) as? NSObject.Type,
        workspaceClass.responds(to: defaultWorkspace),
        let workspace = workspaceClass.perform(defaultWorkspace)?.takeUnretainedValue() as? NSObject,
        workspace.responds(to: openByBundleID),
        let implementation = class_getMethodImplementation(type(of: workspace), openByBundleID)
      else {
        return false
      }
      let open = unsafeBitCast(implementation, to: Open.self)
      // `Open` takes the Objective-C string the C-convention call needs.
      // swiftlint:disable:next legacy_objc_type
      return open(workspace, openByBundleID, bundleID as NSString)
    }
  #else
    static func open(bundleID _: String) -> Bool { false }
  #endif
}
