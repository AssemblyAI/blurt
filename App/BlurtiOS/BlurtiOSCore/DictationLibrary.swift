package import BlurtEngine
package import Foundation
import Observation
import os

/// A phone-local projection of the engine's saved history. The keyboard
/// extension never receives this list, and each keyboard appearance starts with a fresh
/// prompt ring even when the Library contains older dictations.
@MainActor
@Observable
package final class DictationLibrary {
  package private(set) var entries: [SavedTranscript] = []
  package var saveFailed = false
  @ObservationIgnored private let store: TranscriptStore?
  @ObservationIgnored private let loadStore: @Sendable (TranscriptStore) async -> [SavedTranscript]
  @ObservationIgnored private var opened = false
  /// The one load has begun. Stays true: `open()` never reads the disk twice.
  @ObservationIgnored private var openStarted = false
  @ObservationIgnored private var deletedBeforeOpen: Set<UUID> = []
  @ObservationIgnored private var importing = false
  @ObservationIgnored private var pending: Task<Void, Never>?
  // Keep each inbox receipt until the write that includes it succeeds. A
  // retry can come from Try Again, a later edit, or another activation.
  @ObservationIgnored private var pendingImports: [URL: (addition: KeyboardResult?, defaults: UserDefaults)] = [:]

  package init(
    store: TranscriptStore?,
    loadStore: @escaping @Sendable (TranscriptStore) async -> [SavedTranscript] = { store in
      await Task.detached { store.load() }.value
    }
  ) {
    self.store = store
    self.loadStore = loadStore
  }

  /// A match buried in a long passage should be visible within the two-line preview.
  package static func preview(_ text: String, matching query: String, startAtMatch: Bool = false) -> String {
    guard let match = LibraryFilter.Query(query)?.range(in: text) else {
      return text
    }
    let prefix = text[..<match.lowerBound]
    // At accessibility sizes the preceding words alone can fill both lines.
    let tail = prefix.suffix(startAtMatch ? 0 : 16)
    guard tail.startIndex != prefix.startIndex || tail.contains(where: \.isNewline) else {
      return text
    }
    // Keep a few preceding words when they fit, without pushing a match
    // below the first line or leading with a fragment of a word.
    let boundary = tail.lastIndex(where: \.isNewline) ?? tail.firstIndex(where: \.isWhitespace)
    let start = boundary.map { text.index(after: $0) } ?? match.lowerBound
    return "…" + text[start...]
  }

  /// The coordinator reads once before importing keyboard results. Any notes
  /// saved or deleted before the initial disk load completes are merged rather
  /// than overwritten.
  package func open() async {
    guard !openStarted, let store else {
      return
    }
    openStarted = true
    let loaded = await loadStore(store)
    opened = true
    if entries.isEmpty, deletedBeforeOpen.isEmpty {
      entries = loaded
    } else {
      let merged = TranscriptStore.merging(entries, saved: loaded)
        .filter { !deletedBeforeOpen.contains($0.id) }
      deletedBeforeOpen.removeAll()
      entries = merged
      save()
    }
  }

  package func importKeyboardResults(from directory: URL?, defaults: UserDefaults) async {
    guard let directory, opened, !importing else {
      return
    }
    importing = true
    defer { importing = false }
    // A retry can finish and remove a file while the directory is being
    // read. Its entry is already accounted for, even if deleted meanwhile.
    let staged = Set(pendingImports.keys)
    let files = await Task.detached { KeyboardResult.pending(in: directory) }.value
    guard !files.isEmpty else {
      return
    }
    var ids = Set(entries.map(\.id))
    for (file, result) in files where !staged.contains(file) {
      let isNew = ids.insert(result.entry.id).inserted
      if isNew { entries.append(result.entry) }
      pendingImports[file] = (isNew ? result : nil, defaults)
    }
    guard !pendingImports.isEmpty else {
      return
    }
    entries.sort { $0.date > $1.date }  // mutate-ok: entries dated alike have no order to keep
    save()
    await flush()
  }

  private func finishImports(_ files: [URL]) {
    for file in files {
      if let receipt = pendingImports.removeValue(forKey: file), let result = receipt.addition {
        DictationStats.record(result.entry.text, spokenFor: result.duration, in: receipt.defaults)
      }
      do {
        try FileManager.default.removeItem(at: file)
      } catch {
        HostIdentity.current.logger("Library").error("Could not remove imported keyboard result.")
      }
    }
  }

  /// Save the edited text once. Manual edits do not count as newly dictated words.
  package func saveNote(_ text: String) {
    guard let note = text.trimmedNonEmpty() else {
      return
    }
    entries.insert(SavedTranscript(kind: .dictation, date: Date(), text: note), at: 0)
    save()
  }

  package func delete(_ id: UUID) {
    if !opened { deletedBeforeOpen.insert(id) }
    entries.removeAll { $0.id == id }
    save()
  }

  /// Serialize atomic replacements off the main actor. Coalesce changes
  /// made during a write into a single follow-up with the latest snapshot.
  package func save() {
    guard let store, opened, pending == nil else {
      return
    }
    pending = Task { [self] in
      repeat {
        let snapshot = entries
        let imports = Array(pendingImports.keys)
        let result = await Task.detached { try store.save(snapshot) }.result
        if case .failure = result {
          saveFailed = true
          break
        }
        saveFailed = false
        finishImports(imports)
        if entries == snapshot, pendingImports.isEmpty { break }
      } while true
      pending = nil
    }
  }

  package func flush() async {
    await pending?.value
  }
}
