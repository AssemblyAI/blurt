#if os(macOS)
  import ApplicationServices
  import CoreGraphics

  extension AXRead.Node: ScreenNode {
    var subrole: String? { string(kAXSubroleAttribute) }
    var title: String? { string(kAXTitleAttribute) }
    var nodeDescription: String? { string(kAXDescriptionAttribute) }
    var placeholder: String? { string(kAXPlaceholderValueAttribute) }
    var isPressable: Bool { AXRead.isPressable(element) }
    var titleElement: AXRead.Node? { element(kAXTitleUIElementAttribute).map { AXRead.Node($0) } }
  }

  extension AXRead {
    /// One element as a walk sees it: its common attributes fetched in one
    /// round trip (`AXUIElementCopyMultipleAttributeValues`) the first time any
    /// is asked for, rather than a call each, and its children and value kept
    /// once read — so a walk and the row-name lookup inside it share them.
    /// Never `AXValue` in the batch: for a text field that's what the user
    /// typed, so it's read on its own, and only for a role whose value is its
    /// name. One read in one task: not `Sendable`, and it needn't be.
    final class Node {
      /// The attributes one round trip fetches: what `describe`, `names`, a
      /// walk's children, a frame, a scroll area's parent and a menu item's
      /// enabled state read.
      static let batch: [String] = [
        kAXRoleAttribute, kAXSubroleAttribute, kAXPositionAttribute, kAXSizeAttribute, kAXTitleAttribute,
        kAXDescriptionAttribute, kAXPlaceholderValueAttribute, kAXChildrenAttribute, kAXTitleUIElementAttribute,
        kAXParentAttribute, kAXEnabledAttribute,
      ]

      let element: AXUIElement
      private let batch: [String]
      /// `batch`, read the first time any of it is asked for.
      private lazy var attributes: [String: CFTypeRef] = Self.read(element, batch)

      var role: String? { string(kAXRoleAttribute) }

      lazy var children: [Node] = (attribute(kAXChildrenAttribute) as? [AXUIElement] ?? []).map { child in
        Node(AXRead.capped(child))
      }

      var frame: CGRect? {
        guard
          let position = attribute(kAXPositionAttribute).flatMap({ AXRead.decode($0, .cgPoint, CGPoint.zero) }),
          let size = attribute(kAXSizeAttribute).flatMap({ AXRead.decode($0, .cgSize, CGSize.zero) })
        else {
          return nil
        }
        return CGRect(origin: position, size: size)
      }

      /// Its `AXValue`, read once, alone. Asked only for a value-named role
      /// (`nameValue`) or a row's text inside it (`ScreenSnapshot.firstText`):
      /// never a text entry's contents.
      lazy var rawValue: String? = AXRead.string(element, kAXValueAttribute)

      init(_ element: AXUIElement, batch: [String] = Node.batch) {
        self.element = element
        self.batch = batch
      }

      /// `batch` in one call. An attribute the element doesn't have comes back
      /// as an `AXValue` holding an `AXError`, and is left out.
      private static func read(_ element: AXUIElement, _ batch: [String]) -> [String: CFTypeRef] {
        var values: CFArray?
        guard
          unsafe AXUIElementCopyMultipleAttributeValues(
            element, batch as CFArray, AXCopyMultipleAttributeOptions(rawValue: 0), &values
          ) == .success,
          let array = values as? [CFTypeRef]
        else {
          return [:]
        }
        var read: [String: CFTypeRef] = [:]
        for (name, value) in zip(batch, array) where AXRead.decode(value, .axError, AXError.success) == nil {
          read[name] = value
        }
        return read
      }

      /// One of `batch`'s attributes, nil when the element doesn't have it.
      func attribute(_ name: String) -> CFTypeRef? { attributes[name] }

      func string(_ name: String) -> String? { (attribute(name) as? String)?.trimmedNonEmpty() }

      func element(_ name: String) -> AXUIElement? {
        attribute(name).flatMap(AXRead.asElement).map(AXRead.capped)
      }
    }
  }
#endif
