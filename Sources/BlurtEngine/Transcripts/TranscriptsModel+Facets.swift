#if os(macOS)
  import Foundation

  // The sheet's facets — Full, Plain text, the stock transforms and Custom:
  // selecting one, fetching it on the LLM Gateway, and saving what comes back.
  // Split from TranscriptsModel.swift for the type-body budget.
  @MainActor
  extension TranscriptsModel {
    /// Shows `facet`, fetching it if it hasn't been (or failed last time).
    /// Custom with no request yet only selects; the popover asks for one.
    public func select(_ facet: TranscriptFacet) {
      if facet != selection { reading.stop() }
      selection = facet
      switch contents[facet] {
      case .loading, .ready:
        return

      case .failed, nil:
        fetch(facet)
      }
    }

    /// Applies a new custom request, replacing the previous custom result.
    public func applyCustom(_ request: String) {
      guard let trimmed = request.trimmedNonEmpty() else {
        return
      }
      if selection == .custom { reading.stop() }
      customRequest = trimmed
      tasks[.custom]?.cancel()
      contents[.custom] = nil
      select(.custom)
    }

    /// Fetches the selected facet again after a failure.
    public func retry() { fetch(selection) }

    private func fetch(_ facet: TranscriptFacet) {
      guard let transform = facet.transform(custom: customRequest),
        case .ready(let transcript) = contents[.full]
      else {
        return
      }
      contents[facet] = .loading
      let request = customRequest
      // The entry it's for, not whatever is open when it lands: a recording
      // can take the page over meanwhile (`startRecording`).
      let entryID = openEntry?.id
      tasks[facet]?.cancel()
      tasks[facet] = Task { [weak self, llm] in
        let content: Content
        do {
          content = .ready(try await llm.apply(transform, to: transcript))
        } catch URLError.notConnectedToInternet {
          content = .failed("Check your internet connection and try again.")
        } catch {
          content = .failed(error.localizedDescription)
        }
        guard !Task.isCancelled, let self else {
          return
        }
        if openEntry?.id == entryID, contents[.full] == .ready(transcript) { contents[facet] = content }
        if case .ready(let text) = content {
          remember(text, for: facet, request: request, in: entryID, matching: transcript)
        }
      }
    }

    /// Saves a fetched transform onto the history entry `id`, unless its
    /// transcript has since been replaced (e.g. by diarization).
    private func remember(
      _ text: String,
      for facet: TranscriptFacet,
      request: String,
      in id: SavedTranscript.ID?,
      matching transcript: String
    ) {
      guard let id, let index = history.firstIndex(where: { $0.id == id }), history[index].text == transcript else {
        return
      }
      history[index].results[facet.rawValue] = text
      if facet == .custom { history[index].customRequest = request }
      save()
    }
  }
#endif
