#if os(macOS)
  import Observation

  /// The read-aloud session belongs to one selection. A delayed start from a
  /// stopped read must not light up the next read, even on the same facet.
  @MainActor
  @Observable
  final class TranscriptReading {
    private(set) var facet: TranscriptFacet?
    private(set) var started = false
    private let reader: TextReader
    @ObservationIgnored private var task: Task<Void, Never>?
    @ObservationIgnored private var generation = 0

    init(reader: TextReader) { self.reader = reader }

    func start(_ text: String, facet: TranscriptFacet) {
      self.facet = facet
      let ticket = generation
      let onStart: @Sendable () -> Void = { [weak self] in
        Task { @MainActor [weak self] in
          guard let self, generation == ticket else {
            return
          }
          started = true
        }
      }
      task = Task { [weak self, reader] in
        try? await reader.read(text, onStart: onStart)
        guard !Task.isCancelled, let self, generation == ticket else {
          return
        }
        stop()
      }
    }

    func stop() {
      generation += 1
      task?.cancel()
      task = nil
      facet = nil
      started = false
    }
  }
#endif
