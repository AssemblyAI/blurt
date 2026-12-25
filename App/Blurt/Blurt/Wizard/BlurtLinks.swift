import BlurtEngine
import Foundation

/// The app's outbound links, in the Help menu (`BlurtCommands`).
enum BlurtLinks {
  /// The repo's GitHub issues.
  static let reportBug = URL(staticString: "https://github.com/AssemblyAI/blurt/issues")

  /// LinkedIn's share intent. It takes only a URL to share, so this one
  /// carries no message.
  static let shareOnLinkedIn = URL(staticString: "https://www.linkedin.com/sharing/share-offsite/")
    .appending(queryItems: [URLQueryItem(name: "url", value: "https://www.assemblyai.com/blurt")])
}
