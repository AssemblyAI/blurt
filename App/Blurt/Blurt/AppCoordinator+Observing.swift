import BlurtEngine

extension AppCoordinator {
  /// Spawns a MainActor observer that runs `action` for each value of `stream`
  /// until cancelled — the shared shape behind the level/transcript observers.
  func observe<Value>(
    _ stream: AsyncStream<Value>,
    _ action: @escaping @MainActor (AppCoordinator, Value) -> Void
  ) -> Task<Void, Never> {
    observe(stream: { stream }, perform: action)
  }

  /// Spawns a MainActor observer over an asynchronously obtained `AsyncStream`,
  /// shared by the session phase/preview streams as well as direct streams.
  func observe<Value>(
    stream makeStream: @escaping @MainActor () async -> AsyncStream<Value>,
    perform action: @escaping @MainActor (AppCoordinator, Value) -> Void
  ) -> Task<Void, Never> {
    Task { [weak self] in
      let stream = await makeStream()
      for await value in stream {
        guard let self else {
          return
        }
        if Task.isCancelled {
          return
        }
        action(self, value)
      }
    }
  }

  /// Forwards revisable live dictation previews from `DictationSession` to the
  /// overlay pill's floating preview bubble.
  func observePreviews() -> Task<Void, Never> {
    let pipeline = session
    return observe(
      stream: { await pipeline.previewStream(alreadyShowing: "") },
      perform: { $0.overlay?.pushPreview($1) }
    )
  }
}
