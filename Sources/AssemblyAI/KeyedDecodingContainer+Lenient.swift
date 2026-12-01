extension KeyedDecodingContainer {
  /// The key's string, or nil when it is missing, null, or of another type.
  ///
  /// What every error body is read with: each field on its own, so one of an
  /// unexpected type (FastAPI's validation array for `detail`, a numeric
  /// `code`) doesn't cost the others. `decodeIfPresent` would throw on the
  /// wrong type, and `try?` around it would yield `String??`.
  func lenientString(forKey key: Key) -> String? {
    try? decode(String.self, forKey: key)
  }
}
