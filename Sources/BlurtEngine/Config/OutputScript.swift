/// Which script the dictation API's server-side cleanup rewrite writes in.
/// Native, the unset default, leaves the rewrite as it is: each language in the
/// script it is normally written in. Roman asks the rewrite to spell words from
/// languages not normally written in Latin letters the way people type them in chat
/// ("kal milte hain" rather than Devanagari), English words untouched. The API has no
/// field for this, so it rides the cleanup instruction (`BlurtAssemblyAI`'s
/// `CleanupInstruction`) and is best-effort. The raw value is what `OutputScriptStore`
/// persists, so it follows `DefaultsKey`'s rule: rename a case freely, its raw value
/// never.
public enum OutputScript: String, CaseIterable, Sendable {
  /// The rewrite as it always was. Adds nothing to the request.
  case native = "Native"
  /// Romanized chat spelling for languages not normally written in Latin letters.
  case roman = "Roman"

  /// The Settings tooltip on the picker.
  public static let guidance =
    "Roman letters asks the rewrite to spell languages like Hindi or Russian the way you'd text them. Best effort."

  /// Menu-picker title.
  public var label: String {
    switch self {
    case .native:
      return "Native script"

    case .roman:
      return "Roman letters"
    }
  }

  /// Decodes a persisted raw value, falling back to Native for unset ("") or
  /// unknown values. The single decode-with-default rule shared by
  /// `OutputScriptStore` and the `@AppStorage` view that reads the raw slot.
  public static func fromPersisted(_ raw: String) -> Self {
    Self(rawValue: raw) ?? .native
  }
}
