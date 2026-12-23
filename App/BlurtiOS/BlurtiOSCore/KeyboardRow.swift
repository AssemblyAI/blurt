package import CoreFoundation

/// One horizontal row of keys with its cell height and optional side inset.
package nonisolated struct KeyboardRow: Equatable, Hashable, Sendable {
  package let items: [KeyItem]
  package let height: CGFloat
  package let isCenteredSubset: Bool
  package let usesSideGap: Bool

  package init(
    items: [KeyItem],
    height: CGFloat,
    isCenteredSubset: Bool = false,
    usesSideGap: Bool = false
  ) {
    self.items = items
    self.height = height
    self.isCenteredSubset = isCenteredSubset
    self.usesSideGap = usesSideGap
  }
}
