/// Which model the dictation API's server-side cleanup rewrite runs on — the
/// request's `rewrite_mode` option. Smart, the unset default, asks for the
/// larger model that rewrites better and takes longer; Fast opts back in to the
/// quicker one every request used before Smart became the default. The raw value is what `RewriteModeStore` persists, so it
/// follows `DefaultsKey`'s rule: rename a case freely, its raw value never.
public enum RewriteMode: String, CaseIterable, Sendable {
  /// The quicker rewrite model. Sent explicitly as `rewrite_mode: "fast"`: the
  /// service's default when the key is absent has been Smart since November 2026.
  case fast = "Fast"
  /// The larger rewrite model, and the unset default (`fromPersisted`). It has a longer server-side path, and a rewrite
  /// that misses the route's budget comes back as `llm_error` and degrades to the
  /// verbatim transcript (`AssemblyAITranscriber.transcript(from:enhanced:instruction:)`).
  case smart = "Smart"

  /// The Settings footer sentence under the picker.
  public static let guidance = "Smart uses a larger model for better rewrites; Fast is quicker."

  /// Menu-picker title.
  public var label: String {
    switch self {
    case .fast:
      return "Fast"

    case .smart:
      return "Smart"
    }
  }

  /// Decodes a persisted raw value, falling back to Smart for unset ("") or
  /// unknown values. The single decode-with-default rule shared by
  /// `RewriteModeStore` and the `@AppStorage` view that reads the raw slot.
  public static func fromPersisted(_ raw: String) -> Self {
    Self(rawValue: raw) ?? .smart
  }
}
