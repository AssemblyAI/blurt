/// The single source of truth for UI-test–facing strings: accessibility
/// identifiers, window titles, the launch argument, and the offline sentinel API
/// keys. Compiled into *both* the Blurt app target and the BlurtUITests bundle
/// (see `project.yml` — the file is listed under both targets' `sources`), so the
/// app's production views and the XCUITest suite reference the same constants
/// instead of hand-duplicating literals across three places. Each target compiles
/// its own copy from this one file, so editing here updates both at once.
///
/// Plain `Sendable` string constants, so they're readable from any isolation in
/// either target (the app defaults declarations to `@MainActor`; the test bundle
/// does not).
enum UITestIdentifiers {
  /// Passed to `XCUIApplication.launchArguments` to put the app in UI-test mode
  /// (offline stub pipeline + harness window); read by `UITestMode`.
  static let launchArgument = "-BlurtUITest"
  /// Opt-in flag that forces the fully-configured "ready" state (saved key + all
  /// permissions granted) so the main window renders `ReadyView` instead of the
  /// setup wizard — the test host can't grant real TCC permissions. Read by
  /// `UITestMode.isReadyStateRequested`; opted into per test.
  static let readyLaunchArgument = "-BlurtUITestReady"

  // Window titles the XCUITest suite queries, sourced from the `Window(_:id:)`
  // declarations in `BlurtApp.swift`.
  static let mainWindowTitle = "Blurt"
  /// The main window's toolbar Filter menu, over the Library.
  static let libraryFilterMenu = "main.toolbar.filter"
  static let harnessWindowTitle = "Blurt UI Test Harness"
  /// The harness `Window`'s scene id.
  static let harnessWindowID = "uitest.harness"

  // The Settings panes' tab labels (`SettingsWindowRoot` renders them; the
  // XCUITest suite clicks them). macOS also titles a preferences window after
  // its selected pane, so the General label doubles as the Settings window's
  // opening title (see `openSettingsWindow` in `BlurtUITestCase+Windows`).
  static let generalSettingsTab = "General"
  static let keysSettingsTab = "Keys"
  static let soundsSettingsTab = "Sounds"
  static let readAloudSettingsTab = "Read Aloud"
  static let stylesSettingsTab = "Styles"
  static let advancedSettingsTab = "Advanced"
  static let vocabularySettingsTab = "Vocabulary"

  // Test-harness controls (set in `UITestHarnessView.swift`).
  static let transcriptField = "uitest.transcript"
  static let setKeyButton = "uitest.setKey"
  static let startButton = "uitest.start"
  static let stopButton = "uitest.stop"
  static let cancelButton = "uitest.cancel"
  static let harnessKeyPicker = "harness.key.picker"
  static let harnessSetDictate = "harness.key.dictate"
  static let harnessSetReadAloud = "harness.key.readAloud"
  static let harnessSetAsk = "harness.key.ask"
  static let harnessSetOff = "harness.key.off"
  static let hotkeyTapReleaseButton = "harness.hotkey.tapRelease"
  static let harnessSetTapMode = "harness.key.tapMode"
  static let spokenStyleLabel = "harness.spokenStyle"
  static let spokenLabel = "harness.spoken"
  static let readingLabel = "harness.reading"
  static let sentStyleLabel = "harness.sentStyle"
  /// What the stub selection read returns: the text a read-aloud key reads.
  static let cannedSelection = "The selected paragraph to read aloud."
  static let hotkeyPressButton = "uitest.hotkeyPress"
  static let hotkeyReleaseButton = "uitest.hotkeyRelease"
  static let statusLabel = "uitest.status"
  static let pastedLabel = "uitest.pasted"
  static let transcriptEchoLabel = "uitest.transcriptEcho"

  // Settings/wizard controls (set on the step views).
  // The API-key row and the sheet it opens (`APIKeyStepView`). `connect` /
  // `change` are the same row button under its two titles; the rest live in the
  // sheet.
  static let apiKeyConnect = "settings.apiKey.connect"
  static let apiKeyChange = "settings.apiKey.change"
  static let apiKeyNotConnected = "settings.apiKey.notConnected"
  static let apiKeySavedStatus = "settings.apiKey.savedStatus"
  static let apiKeyRejectedNote = "settings.apiKey.rejectedNote"
  static let apiKeyField = "settings.apiKey.field"
  static let apiKeyReveal = "settings.apiKey.reveal"
  static let apiKeyGetKey = "settings.apiKey.getKey"
  static let apiKeySave = "settings.apiKey.save"
  static let apiKeyCancel = "settings.apiKey.cancel"
  static let apiKeyError = "settings.apiKey.error"
  static let keyTermsField = "settings.keyTerms.field"
  /// The one tap/hold mode for every key, under the Keys tab's table.
  static let activationPicker = "settings.activation.picker"
  static let micPicker = "settings.mic.picker"
  static let harnessSetCommand = "harness.key.setCommand"
  static let harnessSetRewrite = "harness.key.setRewrite"
  static let harnessSetCompose = "harness.key.setCompose"
  /// What the stub planner was asked to plan, and what the stub performer did.
  static let plannedLabel = "harness.planned"
  static let performedLabel = "harness.performed"
  static let noticeLabel = "harness.notice"
  nonisolated static let unrecognizedCommand = "Blurt couldn’t follow that command. Try saying it another way."
  static let developerToggle = "settings.developer.toggle"
  static let developerShowLogs = "settings.developer.showLogs"
  static let enhancedTranscriptsToggle = "settings.enhancedTranscripts.toggle"
  static let pauseMediaToggle = "settings.pauseMedia.toggle"
  static let rewriteModePicker = "settings.rewriteMode.picker"
  static let outputScriptPicker = "settings.outputScript.picker"
  static let readAloudVoicePicker = "settings.readAloud.voice"
  static let readAloudSpeedPicker = "settings.readAloud.speed"
  static let readAloudSkipsJargonToggle = "settings.readAloud.skipsJargon"
  static let noSoundKeys = "settings.sounds.noKeys"
  static let disabledStyleKeys = "settings.keys.stylesDisabled"
  static let updateCheck = "settings.update.check"
  static let updateAutoCheck = "settings.update.autoCheck"
  /// The Advanced pane's "Reset…" button (`SettingsWindowRoot`'s reset section).
  /// Only the row button is identified: the confirmation it opens is an alert,
  /// whose buttons the suite addresses by title.
  static let installReset = "settings.reset.button"
  // The Styles section and the sheet it opens (`SettingsWindowRoot`). The Edit
  // buttons are per-profile, so they are indexed by row rather than named one
  // by one — the identifier has to be distinct per control, and the profiles
  // themselves are user-named (see `styleProfileEdit(_:)` below).
  static let styleProfileAdd = "settings.styleProfiles.add"
  static let styleProfileName = "settings.styleProfiles.name"
  static let styleProfileInstructions = "settings.styleProfiles.instructions"
  static let styleProfileSave = "settings.styleProfiles.save"
  static let styleProfileCancel = "settings.styleProfiles.cancel"
  static let styleProfileDelete = "settings.styleProfiles.delete"
  // The Vocabulary pane's text-shortcut table and its sheet
  // (`TextShortcutsSection`). Rows are opened by double-click, so the table is
  // identified rather than a per-row button.
  static let textShortcutTable = "settings.textShortcuts.table"
  static let textShortcutAdd = "settings.textShortcuts.add"
  static let textShortcutRemove = "settings.textShortcuts.remove"
  static let textShortcutEdit = "settings.textShortcuts.edit"
  static let textShortcutTrigger = "settings.textShortcuts.trigger"
  static let textShortcutExpansion = "settings.textShortcuts.expansion"
  static let textShortcutSave = "settings.textShortcuts.save"
  static let textShortcutCancel = "settings.textShortcuts.cancel"
  static let textShortcutDelete = "settings.textShortcuts.delete"

  /// The main window's style switcher (`ReadyView`). It needs an identifier
  /// because everything else about it is user-named — the pop-up's own value
  /// is whichever style is in effect, so there is no stable label to address
  /// it by.
  static let styleProfilePickerFromMain = "ready.styleProfile.picker"
  /// The empty Recent list's first-dictation prompt. One combined accessibility
  /// element whose text is built from the bound key and activation, so it's
  /// addressed by identifier rather than by how macOS maps its label.
  static let recentEmptyPrompt = "ready.recent.emptyPrompt"

  /// The dictation overlay pill (`OverlayView`).
  static let overlayPill = "overlay.pill"
  /// The live speech preview bubble floating above the pill while recording.
  static let overlayPreview = "overlay.preview"

  /// The harness's pipeline-status read-out values (`UITestHarnessView.statusText`,
  /// a projection of `MenuBarStatus`). Both sides name them from here for the same
  /// reason as `defaultCannedTranscript`: they're compared as strings, so a rename
  /// on one side alone still compiles and every assertion instead burns its full
  /// `waitForLabel` timeout.
  static let statusIdle = "idle"
  static let statusRecording = "recording"
  static let statusTranscribing = "transcribing"

  /// The stub transcriber's default canned transcript
  /// (`UITestState.cannedTranscript`); the suites assert against it rather than
  /// typing a custom one (a headless runner can't give the harness's text field
  /// keyboard focus), so both sides must agree on the value.
  static let defaultCannedTranscript = "hello world"

  // Sentinel API keys the offline UI-test validation recognizes
  // (`UITestKeyValidation`); the suite types these to drive the settings paths.
  static let validAPIKey = "uitest-valid-key"
  static let invalidAPIKey = "uitest-invalid-key"
  static let unreachableAPIKey = "uitest-unreachable-key"

  // MARK: Transcription and history

  /// Seeds the (throwaway) history with known entries before the app reads it:
  /// a two-speaker recording, a dictation and a read-aloud clip.
  static let seedHistoryLaunchArgument = "-BlurtUITestSeedHistory"
  static let seededRecordingTitle = "Quarterly Planning Sync"
  static let seededRecordingSpeakerA = "Let's start with the roadmap."
  static let seededRecordingSpeakerB = "The launch moves to Friday."
  static let seededDictationText = "Ship it on Friday."
  static let seededReadText = "The quarterly numbers look strong."
  /// Transcribes a sample file at launch through the canned async-API
  /// transport — XCUITest can't drive a Finder drag.
  static let transcribeSampleLaunchArgument = "-BlurtUITestTranscribeSample"
  /// What the canned transport transcribes any file to, and calls it.
  static let cannedFileSpeakerA = "Welcome to the design review."
  static let cannedFileSpeakerB = "Thanks, glad to be here."
  static let cannedFileTitle = "Design Review Kickoff"
  /// What the canned gateway returns for any task.
  static let cannedTaskResult = "Canned task result for the transcript."
  static let recentList = "recent.list"
  static let recordingNameField = "recording.name"
  static let renameRecordingButton = "recording.rename"
  static let transcribeRecordButton = "transcribe.record"
  /// The live recording page's placeholder and controls (`LiveRecordingView`).
  static let liveRecordingListening = "Listening…"
  static let liveRecordingStop = "liveRecording.stop"
  static let liveRecordingPause = "liveRecording.pause"
  static let liveRecordingDiscard = "liveRecording.discard"
  /// The harness's live-session controls (`UITestLiveSession`): release the
  /// scripted session's next turn, or fail the session.
  static let harnessLiveNextTurn = "harness.live.nextTurn"
  static let harnessLiveFail = "harness.live.fail"
  /// The scripted live session's turns, in the order Next Turn releases them:
  /// speaker A's partial, then its final; then speaker B's.
  static let livePartialA = "Hello"
  static let liveFinalA = "Hello everyone, thanks for coming."
  static let livePartialB = "Happy"
  static let liveFinalB = "Happy to be here."
  static let transcribeBrowseButton = "transcribe.browse"
  static let autoRecordToggle = "settings.autoRecordMeetings"
  static let autoRecordTitle = "Auto-record meetings"
  /// The open item's toolbar View menu.
  static let facetPicker = "facet.picker"

  // Identifiers built per row: the rows themselves are user-named or open-ended,
  // so each control's identifier carries the row's title, keycode or index.

  /// One per action row on the Keys tab — its key pop-up — suffixed with the
  /// row's title ("Dictate", "Read Selection Aloud", "Dictate: Casual").
  static func actionKeyPicker(_ action: String) -> String { "settings.actionKey.picker.\(action)" }

  /// One per trigger key that does something, on the Sounds tab, suffixed with its keycode.
  static func keySoundPicker(_ keyCode: Int) -> String { "settings.keySound.picker.\(keyCode)" }

  static func previewButton(for picker: String) -> String { "\(picker).preview" }

  /// One Edit button per style profile (the Styles section), by row.
  static func styleProfileEdit(_ index: Int) -> String { "settings.styleProfiles.edit.\(index)" }
}
