public import BlurtEngine

/// AssemblyAI's read-aloud voices: what `AssemblyAISpeechSynthesizer` offers
/// the engine (`SpeechSynthesizing.voices`) and the Settings picker lists.
///
/// Every one is a voice-library voice, named by its `aai-` library slug, as the
/// TTS docs' Voices page (https://www.assemblyai.com/docs/tts/voices) names
/// them: the service has no separate set of built-in voices. English only,
/// because a read sends no `language`: without one a voice speaks the language
/// it was recorded in, so a Spanish voice would read an English selection as
/// Spanish. A voice that has not been used recently can take a little longer to
/// start its first read after a quiet spell.
extension ReadAloudVoice {
  /// The service's own English default, `aai-kyla`, so an untouched install
  /// sounds as a session with no `voice_id` would. First in `assemblyAI`.
  public static let assemblyAIDefaultID = "aai-kyla"

  /// Every voice, the default leading, the rest by name.
  public static let assemblyAI: [Self] =
    [voice("Kyla", accent: "American")]
    + [
      ("Aaliyah", "American"), ("Abdiel", nil), ("Annabelle", "American"), ("April", "American"),
      ("Arno", "American"), ("Arvid", "American"), ("Audrey", "American"), ("Brayden", "Irish"),
      ("Buford", "British"), ("Carrie", "British"), ("Charlotte", "American"), ("Cloyd", "British"),
      ("Darla", "American"), ("Dorsey", nil), ("Ernest", "American"), ("Ewald", "American"),
      ("Gregorio", "American"), ("Gunnar", nil), ("Hailey", "American"), ("Hipolito", "American"),
      ("Hoyt", "British"), ("Irwin", "American"), ("Kendra", "American"), ("Lawanda", nil),
      ("Lilla", "British"), ("Montgomery", "American"), ("Nancy", "British"), ("Percival", "British"),
      ("Peter", "American"), ("Sara", "American"), ("Selena", "American"), ("Steven", "Australian"),
      ("Titus", "American"), ("Troy", "Scottish"), ("Wallace", nil), ("Yasmin", "British"),
    ].map { voice($0.0, accent: $0.1) }

  /// The voice `id` names, or the default for nil or an id the list doesn't
  /// hold. The setting is a plain string anyone can `defaults write`, and an id
  /// the service doesn't know refuses the whole read (`3012`), so it is never
  /// passed through. The picker's binding resolves through this too, so a stale
  /// value (such as `aai-jane`, from the retired built-in list) shows as the
  /// voice that will actually speak.
  public static func assemblyAIVoice(id: String?) -> Self {
    assemblyAI.first { $0.id == id } ?? assemblyAI[0]
  }

  private static func voice(_ name: String, accent: String?) -> Self {
    Self(id: slug(name), name: name, accent: accent)
  }

  /// The docs' slugs are `aai-` and the lowercased name, for every voice listed.
  private static func slug(_ name: String) -> String { "aai-" + name.lowercased() }
}
