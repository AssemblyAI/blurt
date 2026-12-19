#if os(macOS)
  // The transcript sheet's Play: what it plays is whatever is showing. On Full,
  // the entry's own audio — the read-aloud clip, the recording, the file. Any
  // other tab (meeting notes, a summary…), and Full for a dictation, which keeps
  // no audio, is read aloud in the user's read-aloud voice. Split from TranscriptsModel.swift for the file-length budget.
  @MainActor
  extension TranscriptsModel {
    /// Whether the showing content has something to play: Full needs audio; a
    /// task result needs its text in hand.
    public var canPlayShown: Bool {
      showsOriginalAudio || selectedText != nil
    }

    /// Full, on an entry that has audio of its own: Play plays that, not a reading.
    public var showsOriginalAudio: Bool {
      selection == .full && openEntry?.hasAudio == true
    }

    /// Whether the showing content is the thing playing now.
    public var isPlayingShown: Bool {
      if showsOriginalAudio {
        return openEntry.map(isPlaying) ?? false
      }
      return reading.facet == selection
    }

    /// The showing content is being read aloud, but its speech is still being
    /// generated — nothing has played yet.
    public var isPreparingShown: Bool {
      !showsOriginalAudio && reading.facet == selection && !reading.started
    }

    /// Plays a saved entry's audio, or stops it if it's playing.
    public func togglePlayback(_ entry: SavedTranscript) {
      guard let url = entry.audioURL else {
        return
      }
      player.toggle(url, id: entry.id)
    }

    /// Whether `entry`'s audio is what's playing.
    public func isPlaying(_ entry: SavedTranscript) -> Bool {
      player.playingID == entry.id
    }

    /// A system control paused this entry's saved audio at its current position.
    public func isPaused(_ entry: SavedTranscript) -> Bool {
      player.pausedID == entry.id
    }

    /// Plays (or stops) what's showing.
    public func togglePlayShown() {
      if showsOriginalAudio {
        reading.stop()
        if let entry = openEntry { togglePlayback(entry) }
        return
      }
      if reading.facet == selection {
        reading.stop()
        return
      }
      guard let text = selectedText else {
        return
      }
      reading.stop()
      player.stop()
      reading.start(text, facet: selection)
    }
  }
#endif
