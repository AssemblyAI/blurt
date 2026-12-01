public import BlurtEngine

/// The one reading of "no key" every AssemblyAI client shares, so each seam
/// reports it the same way (`BlurtError.apiKeyMissing`).
enum APIKeyRequirement {
  /// The key `provider` holds, or `.apiKeyMissing` for none or an empty one.
  static func key(from provider: APIKeyProvider) throws(BlurtError) -> String {
    guard let key = provider(), !key.isEmpty else {
      throw .apiKeyMissing
    }
    return key
  }
}
