import BlurtEngine
import Foundation
import Observation

/// A phone-local projection of the engine's saved history. The keyboard
/// extension never receives this list, and the session starts with a fresh
/// prompt ring even when the Library contains older dictations.
@MainActor
@Observable
package final class DictationLibrary {
  package private(set) var entries: [SavedTranscript] = []
  package var saveFailed = false
  @ObservationIgnored private let store: TranscriptStore?
  @ObservationIgnored private var delivered: Set<UUID> = []
  @ObservationIgnored private var opened = false
  @ObservationIgnored private var importing = false
  @ObservationIgnored private var pending: Task<Void, Never>?

  @ObservationIgnored private let forget: ((UUID) -> Void)?

  package init(store: TranscriptStore?, forget: ((UUID) -> Void)? = nil) {
    self.forget = forget
    self.store = store
  }

  /// A match buried in a long passage should be visible within the two-line preview.
  package static func preview(_ text: String, matching query: String, startAtMatch: Bool = false) -> String {
    let needle = query.trimmingCharacters(in: .whitespacesAndNewlines)
    guard !needle.isEmpty, let match = text.localizedStandardRange(of: needle) else {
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

  /// The coordinator reads once before consuming its buffered snapshots.
  package func open() async {
    if let store {
      entries = await Task.detached { store.load() }.value
      opened = true
    }
  }

  package func importKeyboardResults(from directory: URL?, defaults: UserDefaults) async {
    guard let directory, opened, !importing else {
      return
    }
    importing = true
    defer { importing = false }
    let files = await Task.detached { KeyboardResult.pending(in: directory) }.value
    guard !files.isEmpty else {
      return
    }
    let ids = Set(entries.map(\.id))
    let additions = files.map(\.1).filter { !ids.contains($0.entry.id) }
    entries.append(contentsOf: additions.map(\.entry))
    entries.sort { $0.date > $1.date }
    save()
    await flush()
    guard !saveFailed else {
      return
    }
    for addition in additions {
      DictationStats.record(addition.entry.text, spokenFor: addition.duration, in: defaults)
    }
    for (file, _) in files { try? FileManager.default.removeItem(at: file) }
  }

  package func record(_ ring: RecentDictations) {
    let new = ring.newTranscripts(seen: &delivered)
    guard !new.isEmpty else {
      return
    }
    entries.insert(contentsOf: new, at: 0)
    save()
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
    forget?(id)
    entries.removeAll { $0.id == id }
    save()
  }

  /// Serialize atomic replacements off the main actor. Coalesce changes
  /// made during a write into a single follow-up with the latest snapshot.
  package func save() {
    guard let store, pending == nil else {
      return
    }
    pending = Task { [self] in
      repeat {
        let snapshot = entries
        let result = await Task.detached { try store.save(snapshot) }.result
        if case .failure = result {
          saveFailed = true
          break
        }
        saveFailed = false
        if entries == snapshot { break }
      } while true
      pending = nil
    }
  }

  package func flush() async {
    await pending?.value
  }
}
