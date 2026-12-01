import BlurtEngine

extension SoundPackCatalog {
  /// Read-aloud's cue voices: the same as dictation's, defaulting to the
  /// Juno-106's Brass, so a read sounds unlike a recording starting. Apart from
  /// the generated catalog file, which is the generator's to write.
  static let blurtReadAloud = SoundPackCatalog.blurt.defaulting(to: "juno-0")
  /// Control Your Mac's: the same voices, defaulting to the DX7's Piano 1, so
  /// a command sounds unlike a dictation or a read.
  static let blurtCommand = SoundPackCatalog.blurt.defaulting(to: "rom1a-7")
}

extension CueCatalogs {
  /// Blurt's voices, each cue tied to its catalog here once, so a read-aloud
  /// setting can't be read under dictation's default or the other way round.
  /// Which one a key follows is the engine's rule
  /// (`TriggerKeySoundStore.soundPack(id:action:catalogs:defaults:)`).
  static let blurt = CueCatalogs(dictation: .blurt, readAloud: .blurtReadAloud, command: .blurtCommand)
}
