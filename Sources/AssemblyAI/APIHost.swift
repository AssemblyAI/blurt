import Foundation

/// AssemblyAI's main API host, which the `/v2` routes share: the async
/// transcription API and the key check that lists transcripts. The dictation,
/// TTS and LLM Gateway hosts are each named by the one client that calls them.
enum APIHost {
  static let main = URL(literal: "https://api.assemblyai.com")
}
