/// The host's voice catalog for each cue — dictation's, read-aloud's and
/// Control Your Mac's: the same voices, each cue with its own default, so a
/// read and a command sound unlike a recording starting. The voices are the
/// host's (the engine ships none); this only ties each to its cue.
public struct CueCatalogs: Sendable {
  public let dictation: SoundPackCatalog
  public let readAloud: SoundPackCatalog
  public let command: SoundPackCatalog

  public init(dictation: SoundPackCatalog, readAloud: SoundPackCatalog, command: SoundPackCatalog) {
    self.dictation = dictation
    self.readAloud = readAloud
    self.command = command
  }

  /// `cue`'s catalog, the one its setting decodes against.
  public func catalog(for cue: SoundPackStore.Cue) -> SoundPackCatalog {
    switch cue {
    case .dictation:
      dictation

    case .readAloud:
      readAloud

    case .command:
      command
    }
  }
}
