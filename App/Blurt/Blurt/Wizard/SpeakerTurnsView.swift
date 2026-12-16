import BlurtEngine
import SwiftUI

/// A transcript's speaker turns: each a block with the speaker's name in their
/// colour above what they said, on a faint wash of that colour — so who's
/// talking reads at a glance. Speakers take colours in the order they first
/// speak, from system colours that adapt to dark mode; a turn no speaker was
/// told apart for ("unknown") draws in grey. Lazily stacked: a long meeting's
/// hundreds of turns are laid out only as they scroll into view.
///
/// Equatable on `turns` alone, so a live recording's partials — drawn beside
/// it, not in it — don't re-walk every turn several times a second.
struct SpeakerTurnsView: View, Equatable {
  /// The system colours speakers take, in order.
  static let palette: [Color] = [.blue, .orange, .purple, .pink, .teal, .indigo, .brown, .mint]

  let turns: [SpeakerTurn]

  var body: some View {
    let colors = Self.colors(for: turns)
    LazyVStack(alignment: .leading, spacing: 10) {
      ForEach(Array(turns.enumerated()), id: \.offset) { _, turn in
        if let speaker = turn.speaker {
          TurnBlock(name: SpeakerTurn.displayName(of: speaker), text: turn.text, color: colors[speaker] ?? .secondary)
        } else {
          Text(turn.text).textSelection(.enabled).padding(.horizontal, 8)
        }
      }
    }
  }

  /// Each speaker's colour, by order of first appearance
  /// (`SpeakerTurn.speakerOrder(in:)`); unattributed turns take none, and so
  /// draw in grey.
  static func colors(for turns: [SpeakerTurn]) -> [String: Color] {
    SpeakerTurn.speakerOrder(in: turns).mapValues { palette[$0 % palette.count] }
  }
}
