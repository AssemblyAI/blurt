import AssemblyAI
import BlurtEngine

extension RewriteMode {
  /// What goes on the wire as `rewrite_mode`. Both modes are sent explicitly:
  /// the route's default moved from fast to smart in November 2026, so omitting
  /// the key — what Fast used to do — silently ran Smart.
  var wireValue: DictationRewriteMode {
    switch self {
    case .fast:
      return .fast

    case .smart:
      return .smart
    }
  }
}
