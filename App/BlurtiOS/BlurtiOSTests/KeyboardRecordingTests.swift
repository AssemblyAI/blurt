import AssemblyAI
import BlurtEngine
import Foundation
import Testing

@testable import BlurtiOSCore

@MainActor
@Suite("Keyboard dictation", .serialized)
struct KeyboardRecordingTests {
  final class Recorder: KeyboardRecorder {
    var receive: (@MainActor (Data, Double) -> Void)?
    var failure: (@MainActor () -> Void)?
    var stops = 0

    func start(_ receive: @escaping @MainActor (Data, Double) -> Void, failed: @escaping @MainActor () -> Void) {
      self.receive = receive
      failure = failed
    }

    func speak() {
      receive?(Data(repeating: 1, count: 16_000), 0.75)
    }

    func stop() { stops += 1 }
  }

  final class Inbox {
    var saved: KeyboardResult?

    func save(_ result: KeyboardResult) -> Bool {
      saved = result
      return true
    }
  }

  struct Rig {
    let store: SharedStore
    let model: KeyboardModel
    let field: FakeProxy
    let recorder = Recorder()
    let inbox = Inbox()

    init(store: SharedStore = .scratch(), leftRecordings: LeftRecordingRegistry = LeftRecordingRegistry()) {
      self.store = store
      model = KeyboardModel(store: store, leftRecordings: leftRecordings)
      field = FakeProxy()
      field.before = "Hello"
      model.proxyOverride = field
      let settings = KeyboardPreferences(defaults: store.defaults)
      store.write(settings, forKey: KeyboardPreferences.key)
      model.hasFullAccess = true
      let microphone = recorder
      model.makeRecorder = { microphone }
      model.makeTranscriber = { StubTranscriber(text: "there.") }
      model.saveKeyboardResult = inbox.save
      model.appeared()
    }
  }

  @Test("the same tap starts and finishes, the meter is live and insertion happens only once")
  func startStop() async {
    let rig = Rig()
    let model = rig.model
    #expect(model.voiceState.accessibilityLabel == "Start dictation")
    #expect(model.statusLine == nil)
    model.tapMic()
    #expect(model.voiceState.phase == .connecting)
    #expect(model.statusLine == nil)
    rig.recorder.speak()
    #expect(model.voiceState.isRecording)
    #expect(model.recordingLevel == 0.75)
    #expect(model.recordingSince != nil)
    model.tapMic()
    #expect(rig.recorder.stops == 1)
    #expect(model.voiceState.phase == .processing)
    #expect(await until { model.isSettled })
    rig.recorder.speak()
    #expect(rig.field.before == "Hello there.")
    #expect(rig.model.statusLine == nil)
    #expect(rig.inbox.saved?.entry.text == "there.")
    #expect(rig.inbox.saved?.duration == 0.5)
    #expect(model.canUndoDictation)
    model.undoDictation()
    #expect(rig.field.before == "Hello")
    #expect(rig.inbox.saved?.entry.text == "there.")
  }

  @Test("text is inserted into the active field before persisting the Library queue entry")
  func insertPrecedesLibrarySave() async {
    let rig = Rig()
    var textAtSaveTime: String?
    rig.model.saveKeyboardResult = { result in
      textAtSaveTime = rig.field.before
      return rig.inbox.save(result)
    }
    rig.model.tapMic()
    rig.recorder.speak()
    rig.model.tapMic()
    #expect(await until { rig.model.isSettled })
    #expect(textAtSaveTime == "Hello there.")
    #expect(rig.inbox.saved?.entry.text == "there.")
  }

  @Test("the keyboard inserts and saves the expansion but keeps only spoken words for the next prompt")
  func shortcut() async {
    let rig = Rig()
    let defaults = rig.store.defaults
    TextShortcutStore(defaults: defaults).shortcuts = [TextShortcut(trigger: "my email", expansion: "me@example.com")]
    rig.store.write(KeyboardPreferences(defaults: defaults), forKey: KeyboardPreferences.key)
    rig.model.makeTranscriber = { StubTranscriber(text: "  My email.\n") }
    rig.model.tapMic()
    rig.recorder.speak()
    rig.model.tapMic()
    #expect(await until { rig.model.isSettled })
    #expect(rig.field.before == "Hello me@example.com")
    #expect(rig.inbox.saved?.entry.text == "me@example.com")
    #expect(rig.model.recent.spokenOldestFirst == ["My email."])
    rig.model.disappeared()
    rig.model.appeared()
    #expect(rig.model.recent.entries.isEmpty)
  }

  @Test("A recording uses the live word after the cursor and keeps the original in history")
  func liveBoundary() async {
    let rig = Rig()
    rig.model.tapMic()
    rig.recorder.speak()
    rig.field.after = "friend."
    rig.model.tapMic()
    #expect(await until { rig.model.isSettled })
    #expect(rig.field.before + rig.field.after == "Hello there friend.")
    #expect(rig.inbox.saved?.entry.text == "there.")
  }

  @Test("Appearance and repeated appearance never record, including after upgrading with hands-free enabled")
  func explicitPressRequired() {
    let rig = Rig()
    rig.store.defaults.set(true, forKey: "autoDictate")
    rig.model.disappeared()
    rig.model.tapMic()
    rig.model.appeared()
    rig.model.appeared()
    #expect(rig.model.voiceState.isReady)
    #expect(rig.recorder.receive == nil)
    rig.model.tapMic()
    rig.recorder.speak()
    #expect(rig.model.voiceState.isRecording)
    rig.model.appeared()
    #expect(rig.model.voiceState.isRecording)
    rig.model.disappeared()
    rig.model.appeared()
    #expect(rig.recorder.stops == 1)
    #expect(rig.model.isSettled)
  }

  @Test("no capture without Full Access, a usable configuration and a nonsecure field")
  func eligibility() {
    let rig = Rig()
    rig.model.hasFullAccess = false
    rig.model.tapMic()
    #expect(rig.recorder.receive == nil)
    rig.model.hasFullAccess = true
    rig.field.isSecureTextEntry = true
    rig.model.tapMic()
    #expect(rig.recorder.receive == nil)
    rig.field.isSecureTextEntry = false
    rig.store.remove(forKey: KeyboardPreferences.key)
    rig.model.tapMic()
    #expect(rig.recorder.receive == nil)
  }

  @Test("a missing key or recorder cannot reroute the same tap to the app")
  func dependenciesUnavailable() {
    for missingKey in [true, false] {
      let rig = Rig()
      if missingKey {
        rig.model.makeTranscriber = { nil }
      } else {
        rig.model.makeRecorder = { nil }
      }
      rig.model.tapMic()
      #expect(rig.model.statusLine != nil)
      #expect(rig.model.recording == nil)
      #expect(rig.recorder.receive == nil)
    }
  }

  @Test("a failed start stays in the keyboard and a second tap retries locally")
  func startupFailure() {
    let rig = Rig()
    rig.model.tapMic()
    rig.recorder.failure?()
    #expect(rig.model.recording == nil)
    #expect(rig.model.canRecordHere)
    #expect(rig.model.statusLine?.contains("unavailable") == true)
    #expect(rig.recorder.stops == 1)
    rig.model.tapMic()
    rig.recorder.speak()
    #expect(rig.model.voiceState.isRecording)
    #expect(rig.model.statusLine == nil)
    rig.model.cancel()
  }

  @Test("an interruption too early to transcribe stops capture and delivers nothing")
  func interruptedAtOnce() {
    let rig = Rig()
    rig.model.tapMic()
    rig.recorder.receive?(Data(repeating: 1, count: RecordingLimits.minPCMBytes - 1), 0.5)
    rig.recorder.failure?()
    #expect(rig.model.recording == nil)
    #expect(rig.model.statusLine == "Recording stopped. Try again.")
    #expect(rig.inbox.saved == nil)
    #expect(rig.recorder.stops == 1)
  }

  @Test("a voice note inserts each take without sending it to the Library or recent context")
  func noteDraft() async {
    let rig = Rig()
    rig.field.textContentType = .blurtVoiceNote
    rig.model.tapMic()
    rig.recorder.speak()
    rig.model.tapMic()
    #expect(await until { rig.model.isSettled })
    #expect(rig.field.before == "Hello there.")
    #expect(rig.inbox.saved == nil)
    #expect(rig.model.recent.entries.isEmpty)
  }

  @Test("user terms precede unique contact names and exclude text replacements")
  func dictationTerms() {
    let store = SharedStore.scratch()
    store.keyTerms = ["Blurt"]
    let entries = [
      LexiconEntry(userInput: "blurt", documentText: "blurt"),
      LexiconEntry(userInput: "Smith, Pat", documentText: "Smith, Pat"),
      LexiconEntry(userInput: "omw", documentText: "On my way"),
    ]
    store.write(entries, forKey: BlurtShared.Key.lexicon)
    #expect(KeyboardSuggestions().dictationKeyTerms(in: store) == ["Blurt", "Smith, Pat"])
  }

  @Test("a moved cursor in another document never receives the first field's words")
  func switchedDocument() async {
    let rig = Rig()
    rig.model.tapMic()
    rig.recorder.speak()
    rig.model.tapMic()
    rig.field.documentIdentifier = UUID()
    #expect(await until { rig.model.isSettled })
    #expect(rig.field.before == "Hello")
    #expect(rig.inbox.saved?.entry.text == "there.")
  }

  @Test("keyboard history imports once into the app without duplicating stats")
  func history() async {
    let folder = URL.temporaryDirectory.appending(path: UUID().uuidString)
    defer { try? FileManager.default.removeItem(at: folder) }
    let inbox = folder.appending(path: "inbox")
    let defaults = SharedStore.scratch().defaults
    let date = Date(timeIntervalSince1970: 1_750_000_000)
    let item = SavedTranscript(kind: .dictation, date: date, text: "Good morning")
    let result = KeyboardResult(entry: item, duration: 1.2)
    let history = TranscriptStore(url: folder.appending(path: "library.json"))
    let library = DictationLibrary(store: history)
    #expect(result.enqueue(in: inbox))
    await library.open()
    await library.importKeyboardResults(from: inbox, defaults: defaults)
    #expect(history.load() == [item])
    #expect(KeyboardResult.pending(in: inbox).isEmpty)
    #expect(result.enqueue(in: inbox))
    await library.importKeyboardResults(from: inbox, defaults: defaults)
    #expect(library.entries == [item])
    #expect(DictationStats.load(from: defaults).dictations == 1)
  }
}

extension KeyboardRecordingTests {
  @Test("Preview stays in the keyboard and only the final words reach the field and Library")
  func preview() async {
    let rig = await startPreview()
    #expect(rig.field.before == "Hello")
    #expect(rig.inbox.saved == nil)
    #expect(rig.model.recent.entries.isEmpty)
    rig.model.tapMic()
    #expect(await until { rig.model.isSettled })
    #expect(rig.model.recordingPreview.isEmpty)
    #expect(rig.field.before == "Hello there.")
    #expect(rig.inbox.saved?.entry.text == "there.")
  }

  @Test("Switching fields hides preview and cancellation discards it")
  func discardPreview() async {
    let rig = await startPreview()
    rig.field.documentIdentifier = UUID()
    rig.model.updatePreviewField(rig.field.documentIdentifier)
    #expect(rig.model.recordingPreview.isEmpty)
    rig.model.cancel()
    #expect(rig.field.before == "Hello")
    #expect(rig.inbox.saved == nil)
  }

  @Test("The mic is disabled during startup and processing")
  func micAvailability() {
    let rig = Rig()
    let model = rig.model
    model.tapMic()
    #expect(model.voiceState.dimmed)
    model.tapMic()
    #expect(rig.recorder.stops == 0)
    rig.recorder.speak()
    #expect(model.voiceState.isRecording)
    #expect(model.voiceState.isReady)
    #expect(!model.voiceState.dimmed)
    model.tapMic()
    #expect(model.voiceState.phase == .processing)
    #expect(model.voiceState.dimmed)
    model.tapMic()
    #expect(rig.recorder.stops == 1)
    model.cancel()
  }

  @Test("a press picks up edited terms and a lexicon refresh even if the signal was missed")
  func refreshedTerms() {
    let store = SharedStore.scratch()
    let suggestions = KeyboardSuggestions()
    store.write([LexiconEntry(userInput: "Lee", documentText: "Lee")], forKey: BlurtShared.Key.lexicon)
    store.lexiconRefreshedAt = Date(timeIntervalSince1970: 1)
    suggestions.prepare(store: store)
    #expect(suggestions.dictationKeyTerms(in: store) == ["Lee"])
    store.keyTerms = ["Blurt", "LEE"]
    #expect(suggestions.dictationKeyTerms(in: store) == ["Blurt", "LEE"])
    store.write([LexiconEntry(userInput: "Pat Smith", documentText: "Pat Smith")], forKey: BlurtShared.Key.lexicon)
    store.lexiconRefreshedAt = Date(timeIntervalSince1970: 2)
    #expect(suggestions.dictationKeyTerms(in: store) == ["Blurt", "LEE", "Pat Smith"])
    suggestions.prepare(store: nil)
    store.remove(forKey: BlurtShared.Key.lexicon)
    #expect(suggestions.dictationKeyTerms(in: store) == ["Blurt", "LEE"])
  }

  private func startPreview() async -> Rig {
    let rig = Rig()
    rig.model.makeTranscriber = { StubTranscriber(text: "there.", draft: "their") }
    rig.model.tapMic()
    rig.recorder.speak()
    #expect(await until { rig.model.recordingPreview == "their" })
    return rig
  }
}

extension KeyboardRecordingTests {
  @Test("cancel and pre-speech host departure retire late frames and answers")
  func cancel() async {
    for phase in 0...3 {
      let rig = Rig()
      rig.model.tapMic()
      if phase == 1 || phase == 2 { rig.recorder.speak() }
      if phase == 2 { rig.model.tapMic() }
      if phase == 3 {
        rig.model.hostLeaving()
        #expect(!rig.model.isOnScreen)
      } else {
        rig.model.cancel()
      }
      rig.recorder.speak()
      rig.recorder.failure?()
      await Task.yield()
      #expect(rig.model.recording == nil)
      #expect(rig.field.before == "Hello")
      #expect(rig.inbox.saved == nil)
      #expect(rig.recorder.stops == 1)
    }
  }

  @Test("bounding the cached names preserves the full count and the fitted request")
  func boundedNames() {
    let store = SharedStore.scratch()
    store.keyTerms = ["Blurt", "PAT", "Name 2"]
    let names = [" pat ", "Pat", "  ", "Smith, Lee"] + (0...KeyTerms.termCap).map { "Name \($0)" }
    let entries = names.map { LexiconEntry(userInput: $0, documentText: $0) }
    let lexicon = DictationLexicon(entries)
    #expect(lexicon.nameCount == names.count)
    #expect(lexicon.names.count == KeyTerms.termCap)
    let expected = KeyTerms.fitted(KeyTermList.normalized(store.keyTerms + names))
    #expect(KeyTerms.fitted(store.dictationKeyTerms(including: lexicon.names)) == expected)
  }
}
