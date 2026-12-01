/// Which way the recording edge moved on a pipeline-phase change: the start
/// chime and the music pause on `.began`, the stop chime and the resume on
/// `.ended`. A pure projection of `PipelinePhase` transitions — owned here
/// (rather than in the AppKit `CueSoundPlayer`) so the edge logic is
/// unit-testable, the same split as `OverlayUIState` and `MenuBarStatus`. The
/// AppKit side just acts on whichever edge this resolves to.
public enum RecordingEdge: Equatable, Sendable {
  case began
  case ended
}
