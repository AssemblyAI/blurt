import AssemblyAI
import BlurtEngine
import Observation

extension TranscriptsModel {
  /// A file or recording on its way to a transcript, or one that ended
  /// without one while its page was closed — by entry id, in `jobs`.
  enum Job {
    /// Under way; the run's phase moves as it goes.
    case running(Run)
    /// Ended without a transcript while its page was closed: what the page
    /// says when the entry is next opened. `canRetry`: a failure, not "no
    /// speech", which the same audio would only find again.
    case failed(message: String, canRetry: Bool)
  }

  /// One run's progress, observed on its own: a tick redraws only the bar
  /// that shows it, not every view that reads `jobs` — which changes only as
  /// a run starts or ends.
  @Observable
  final class Run {
    private(set) var phase = AsyncTranscriptionClient.Phase.uploading(fractionSent: 0)

    /// Takes the latest report. An unchanged one isn't written, so nothing
    /// redraws for it.
    func advance(to phase: AsyncTranscriptionClient.Phase) {
      if phase != self.phase { self.phase = phase }
    }
  }

  /// The run for `entry`, if one is under way or ended unseen. Only an entry
  /// with no transcript reads `jobs`, so no other view redraws as runs come
  /// and go.
  func job(for entry: SavedTranscript) -> Job? {
    entry.needsTranscription ? jobs[entry.id] : nil
  }
}
