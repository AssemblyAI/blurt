import Foundation
import Testing

@testable import BlurtiOSCore

extension KeyboardSuggestions {
  /// Load the actual extension resources once. Tests get their own document state.
  private static let testModel: NextWordCPU? = {
    do {
      let plugins = try #require(Bundle.main.builtInPlugInsURL)
      return try NextWordCPU(folder: plugins.appending(path: "BlurtKeyboard.appex/NextWord"))
    } catch {
      Issue.record(error)
      return nil
    }
  }()

  static func withModels() -> KeyboardSuggestions {
    let bar = KeyboardSuggestions()
    bar.predictor = testModel
    return bar
  }
}
