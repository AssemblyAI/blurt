package import CoreFoundation

/// One horizontal row of keys with its cell height and optional side inset or Duo split point.
package nonisolated struct KeyboardRow: Equatable, Hashable, Sendable {
  package let items: [KeyItem]
  package let height: CGFloat
  package let isCenteredSubset: Bool
  package let usesSideGap: Bool
  /// Index dividing `items` into left and right halves on a split keyboard.
  package let splitIndex: Int?

  package var isSplit: Bool { splitIndex != nil }

  package init(
    items: [KeyItem],
    height: CGFloat,
    isCenteredSubset: Bool = false,
    usesSideGap: Bool = false,
    splitIndex: Int? = nil
  ) {
    self.items = items
    self.height = height
    self.isCenteredSubset = isCenteredSubset
    self.usesSideGap = usesSideGap
    self.splitIndex = splitIndex
  }
}
