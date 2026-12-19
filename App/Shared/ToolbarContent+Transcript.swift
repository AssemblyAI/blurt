import SwiftUI

extension ToolbarContent {
  /// Copy stays visible longest. Playback keeps the system priority.
  /// The Mac API back-deploys to 26.1 but requires the 27 SDK to compile.
  @ToolbarContentBuilder
  func transcriptPriority(isCopy: Bool) -> some ToolbarContent {
    #if compiler(>=6.4)
      if #available(iOS 27, macOS 26.1, *) {
        visibilityPriority(isCopy ? .high : .low)
      } else {
        self
      }
    #else
      self
    #endif
  }
}
