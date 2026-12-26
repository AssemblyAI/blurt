import Foundation
import Synchronization
import Testing

@testable import BlurtEngine

@Suite("Live preview text and session fan-out")
struct LivePreviewTests {
  /// Emits scripted preview strings as audio frames arrive, then returns a final transcript.
  private final class PreviewTranscriber: TranscriberProtocol, Sendable {
    let previews: [String]
    let finalText: String
    let receivedPreviewCallback = Mutex(false)
    let firstPreviewSent = AsyncGate()

    init(previews: [String], finalText: String = "Final cleaned text.") {
      self.previews = previews
      self.finalText = finalText
    }

    func transcribe(
      frames: AsyncStream<Data>, sampleRate _: Int, context _: TranscriptionContext?, rewrite: RewriteMode?
    ) async -> DictationTranscript {
      for await _ in frames {
        // Drain audio until recording stops.
      }
      return DictationTranscript(text: finalText, rewrite: rewrite)
    }

    func transcribe(
      frames: AsyncStream<Data>,
      sampleRate _: Int,
      context _: TranscriptionContext?,
      rewrite: RewriteMode?,
      preview: (@Sendable (String) async -> Void)?
    ) async -> DictationTranscript {
      receivedPreviewCallback.withLock { $0 = (preview != nil) }
      for text in previews {
        await preview?(text)
      }
      firstPreviewSent.open()
      for await _ in frames {
        // Drain audio until recording stops.
      }
      return DictationTranscript(text: finalText, rewrite: rewrite)
    }

    func warmUp() {
      // No connection to pre-open in this test double.
    }
  }

  // MARK: - LivePreviewText.latestWords

  @Test("short preview text is returned unchanged")
  func shortUnchanged() {
    #expect(LivePreviewText.latestWords("Meet me on Friday.", limit: 40) == "Meet me on Friday.")
    #expect(LivePreviewText.latestWords("", limit: 40).isEmpty)
    #expect(LivePreviewText.latestWords("Hello", limit: 0).isEmpty)
  }

  @Test("long preview prefers a sentence boundary in the leading third of the tail")
  func sentenceBoundary() {
    let text = "We talked about the roadmap yesterday. Meet me on Friday afternoon."
    let fitted = LivePreviewText.latestWords(text, limit: 34)
    #expect(fitted == "Meet me on Friday afternoon.")
  }

  @Test("long preview without a leading sentence stop trims at a word boundary with an ellipsis")
  func wordBoundary() {
    let text = "one two three four five six seven eight nine ten"
    let fitted = LivePreviewText.latestWords(text, limit: 20)
    #expect(fitted == "…eight nine ten")
  }

  @Test("only a sentence stop in the leading third counts, and the first of several keeps the most")
  func sentenceStopPlacement() {
    // A late stop would leave the preview its last word alone.
    #expect(LivePreviewText.latestWords("alpha beta gamma delta epsilon. Zeta", limit: 20) == "…delta epsilon. Zeta")
    let text = "Intro words. Yes. No. Meet me on Friday afternoon at three"
    #expect(LivePreviewText.latestWords(text, limit: 51) == "Yes. No. Meet me on Friday afternoon at three")
  }

  @Test(
    "periods inside words and numbers are not sentence stops",
    arguments: [
      ("Earlier words 3.14 seconds remain to go", 26, "…3.14 seconds remain to go"),
      ("Earlier words example.com is the address", 27, "…example.com is the address"),
      ("Earlier words café.fr is the address", 23, "…café.fr is the address"),
      ("Earlier words 3.14. Next topic starts now", 28, "Next topic starts now"),
    ])
  func embeddedPeriods(text: String, limit: Int, expected: String) {
    #expect(LivePreviewText.latestWords(text, limit: limit) == expected)
  }

  @Test("CJK sentence punctuation is recognized as a boundary")
  func cjkSentenceBoundary() {
    let text = "昨日はありがとう。今日はよろしくお願いします"
    let fitted = LivePreviewText.latestWords(text, limit: 15)
    #expect(fitted == "今日はよろしくお願いします")
  }

  // MARK: - DictationSession previewStream

  @Test("session publishes live previews while recording and clears on release")
  func publishesAndClearsOnRelease() async {
    let transcriber = PreviewTranscriber(previews: ["Meet", "Meet me on Friday"])
    let session = makeSession(transcriber: transcriber, seams: testSeams())
    let stream = await session.previewStream(alreadyShowing: "")
    let seen = Mutex([String]())
    let sawFinalPreview = AsyncGate()
    let sawCleared = AsyncGate()
    let observer = Task {
      for await text in stream {
        seen.withLock { $0.append(text) }
        if text == "Meet me on Friday" {
          sawFinalPreview.open()
        } else if text.isEmpty {
          sawCleared.open()
        }
      }
    }
    defer { observer.cancel() }

    await session.press()
    await transcriber.firstPreviewSent.wait()
    await sawFinalPreview.wait()
    #expect(await session.previewBroadcaster.current == "Meet me on Friday")

    await session.release()
    await sawCleared.wait()
    #expect(await session.previewBroadcaster.current.isEmpty)
    #expect(seen.withLock { $0 }.last?.isEmpty == true)
  }

  @Test("session clears live preview on cancel")
  func clearsOnCancel() async {
    let transcriber = PreviewTranscriber(previews: ["Draft words"])
    let session = makeSession(transcriber: transcriber, seams: testSeams())
    let stream = await session.previewStream(alreadyShowing: "")
    let sawDraft = AsyncGate()
    let sawCleared = AsyncGate()
    let observer = Task {
      for await text in stream {
        if text == "Draft words" { sawDraft.open() }
        if text.isEmpty { sawCleared.open() }
      }
    }
    defer { observer.cancel() }

    await session.press()
    await transcriber.firstPreviewSent.wait()
    await sawDraft.wait()

    await session.cancel()
    await sawCleared.wait()
    #expect(await session.previewBroadcaster.current.isEmpty)
  }

  @Test(
    "secure and unknown fields never request or display live previews",
    arguments: [TargetSecurity.secure, .unknown]
  )
  func suppressesNonOrdinaryFieldPreview(security: TargetSecurity) async {
    let transcriber = PreviewTranscriber(previews: ["super secret"])
    let field = FocusedFieldContext(
      priorText: nil, selectedText: nil, windowTitle: "Login", fieldLabel: "Password", security: security
    )
    let session = makeSession(transcriber: transcriber, seams: testSeams(field: field))
    let stream = await session.previewStream(alreadyShowing: "")
    let observer = Task {
      for await _ in stream {
        // Keep the subscription alive for the duration of the press.
      }
    }
    defer { observer.cancel() }

    await session.press()
    await transcriber.firstPreviewSent.wait()
    #expect(transcriber.receivedPreviewCallback.withLock { $0 } == false)
    #expect(await session.previewBroadcaster.current.isEmpty)
    await session.cancel()
  }

  @Test("a timed-out field capture never requests or displays live previews")
  func suppressesTimedOutFieldPreview() async {
    let clock = TestClock()
    let transcriber = PreviewTranscriber(previews: ["super secret"])
    let (seams, hung) = hungFieldSeams()
    defer { hung.signal() }
    let session = makeSession(transcriber: transcriber, clock: clock, seams: seams)
    let stream = await session.previewStream(alreadyShowing: "")
    let observer = Task {
      for await _ in stream {
        // Keep the subscription alive for the duration of the press.
      }
    }
    defer { observer.cancel() }

    await session.press()
    await clock.waitUntilSleeping(for: DictationSession.contextWaitBudget)
    clock.advance(by: DictationSession.contextWaitBudget)
    await transcriber.firstPreviewSent.wait()
    #expect(transcriber.receivedPreviewCallback.withLock { $0 } == false)
    #expect(await session.previewBroadcaster.current.isEmpty)
    await session.cancel()
  }
}
