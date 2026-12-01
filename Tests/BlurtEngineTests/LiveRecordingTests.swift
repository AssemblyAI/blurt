import AVFoundation
import CoreAudio
import Foundation
import Synchronization
import Testing

@testable import AssemblyAI
@testable import BlurtAssemblyAI
@testable import BlurtEngine

/// The Record button's pieces that run without hardware or a socket: the
/// recorder's mic + system mix and its 16-bit output, how realtime turns fold
/// into the live transcript, and how `Turn` messages decode.
@Suite("Live recording")
struct LiveRecordingTests {
  // MARK: - Recorder mix

  @Test("each stream is averaged to mono, then the mic and system streams are summed and clamped")
  func mixToMono() {
    var mic: [Float] = [0.25, 0.5]  // mono
    var system: [Float] = [0.5, 0.5, 1, 1]  // stereo, interleaved: two frames
    let list = AudioBufferList.allocate(maximumBuffers: 2)
    defer { unsafe free(list.unsafeMutablePointer) }
    unsafe mic.withUnsafeMutableBytes { micBytes in
      unsafe system.withUnsafeMutableBytes { systemBytes in
        unsafe list[0] = unsafe AudioBuffer(
          mNumberChannels: 1, mDataByteSize: UInt32(micBytes.count), mData: micBytes.baseAddress
        )
        unsafe list[1] = unsafe AudioBuffer(
          mNumberChannels: 2, mDataByteSize: UInt32(systemBytes.count), mData: systemBytes.baseAddress
        )
        let out = UnsafeMutablePointer<Float>.allocate(capacity: 8)
        defer { unsafe out.deallocate() }
        let frames = unsafe MixWriter.mix(list, into: out, capacity: 8, tapBuffers: 1)
        unsafe #expect(Array(UnsafeBufferPointer(start: out, count: frames)) == [0.75, 1])
      }
    }
  }

  @Test("a source that spans several buffers is averaged across all of them, not summed")
  func mixNonInterleavedSources() {
    // A non-interleaved stereo mic (left, right buffers) and an interleaved stereo tap.
    #expect(
      mixed([(1, [0.5, 0.5]), (1, [0.5, 0.5]), (2, [0.25, 0.25, 0.25, 0.25])], tapBuffers: 1) == [0.75, 0.75])
    // The tap non-interleaved too: its two buffers are one source.
    #expect(mixed([(1, [0.5, 0.5]), (1, [0.25, 0.25]), (1, [0.25, 0.25])], tapBuffers: 2) == [0.75, 0.75])
  }

  @Test("the mix is capped at the buffer's capacity")
  func mixCapacity() {
    var mic: [Float] = [0.1, 0.2, 0.3, 0.4]
    unsafe withMonoList(&mic) { list in
      let out = UnsafeMutablePointer<Float>.allocate(capacity: 2)
      defer { unsafe out.deallocate() }
      unsafe #expect(MixWriter.mix(list, into: out, capacity: 2, tapBuffers: 0) == 2)
    }
  }

  @Test("a 48 kHz cycle comes out as 16 kHz PCM and lands in a playable AAC file")
  func mixWriterEndToEnd() throws {
    try withTemporaryDirectory(named: "MixWriterTests") { directory in
      let url = directory.appending(path: "mix.m4a")
      let emitted = Mutex(0)
      let writer = try MixWriter(url: url, inputRate: 48_000, maxFrames: 512, tapBuffers: 1) { pcm in
        emitted.withLock { $0 += pcm.count }
      }
      // A second of audio in 480-frame cycles: a mono mic and a stereo tap.
      var mic = [Float](repeating: 0.2, count: 480)
      var tap = [Float](repeating: 0.1, count: 960)
      let list = AudioBufferList.allocate(maximumBuffers: 2)
      defer { unsafe free(list.unsafeMutablePointer) }
      for _ in 0..<100 {
        unsafe mic.withUnsafeMutableBytes { micBytes in
          unsafe tap.withUnsafeMutableBytes { tapBytes in
            unsafe list[0] = unsafe AudioBuffer(
              mNumberChannels: 1, mDataByteSize: UInt32(micBytes.count), mData: micBytes.baseAddress
            )
            unsafe list[1] = unsafe AudioBuffer(
              mNumberChannels: 2, mDataByteSize: UInt32(tapBytes.count), mData: tapBytes.baseAddress
            )
            unsafe writer.write(UnsafePointer(list.unsafeMutablePointer))
          }
        }
      }
      writer.close()
      // One second at 16 kHz × 2 bytes, less what the resampler still holds.
      #expect(abs(emitted.withLock { $0 } - 32_000) < 1_000)
      let file = try AVAudioFile(forReading: url)
      #expect(file.fileFormat.sampleRate == SystemAudioRecorder.outputSampleRate)
      #expect(file.fileFormat.channelCount == 1)
      #expect(file.length > 12_000)
    }
  }

  @Test("after close, a late cycle is ignored")
  func writerIgnoresAfterClose() throws {
    try withTemporaryDirectory(named: "MixWriterTests") { directory in
      let emitted = Mutex(0)
      let writer = try MixWriter(
        url: directory.appending(path: "mix.m4a"), inputRate: 16_000, maxFrames: 256, tapBuffers: 1
      ) { _ in
        emitted.withLock { $0 += 1 }
      }
      writer.close()
      var mic = [Float](repeating: 0.2, count: 160)
      unsafe withMonoList(&mic) { list in
        unsafe writer.write(UnsafePointer(list.unsafeMutablePointer))
      }
      #expect(emitted.withLock { $0 } == 0)
    }
  }

  /// `MixWriter.mix` over one buffer per `(channels, samples)` pair, in order.
  private func mixed(_ sources: [(channels: UInt32, samples: [Float])], tapBuffers: Int) -> [Float] {
    let list = AudioBufferList.allocate(maximumBuffers: sources.count)
    // Every source's samples in one allocation, each buffer pointing at its own run.
    let samples = sources.flatMap(\.samples)
    let storage = UnsafeMutablePointer<Float>.allocate(capacity: samples.count)
    unsafe storage.initialize(from: samples, count: samples.count)
    let out = UnsafeMutablePointer<Float>.allocate(capacity: 8)
    defer {
      unsafe out.deallocate()
      unsafe storage.deallocate()
      unsafe free(list.unsafeMutablePointer)
    }
    var offset = 0
    for (index, source) in sources.enumerated() {
      unsafe list[index] = unsafe AudioBuffer(
        mNumberChannels: source.channels,
        mDataByteSize: UInt32(source.samples.count * MemoryLayout<Float>.size),
        mData: storage + offset
      )
      offset += source.samples.count
    }
    let frames = unsafe MixWriter.mix(list, into: out, capacity: 8, tapBuffers: tapBuffers)
    return unsafe Array(UnsafeBufferPointer(start: out, count: frames))
  }

  /// A one-buffer `AudioBufferList` over `samples`, a mono cycle, for `body` —
  /// the setup the capacity and after-close tests share.
  @unsafe
  private func withMonoList(_ samples: inout [Float], _ body: (UnsafeMutableAudioBufferListPointer) -> Void) {
    let list = AudioBufferList.allocate(maximumBuffers: 1)
    defer { unsafe free(list.unsafeMutablePointer) }
    unsafe samples.withUnsafeMutableBytes { bytes in
      unsafe list[0] = unsafe AudioBuffer(
        mNumberChannels: 1, mDataByteSize: UInt32(bytes.count), mData: bytes.baseAddress
      )
      body(list)
    }
  }

  // MARK: - Live transcript

  @Test("a turn's partials are replaced by its final; the next turn's partial shows apart")
  func liveTranscript() {
    var live = LiveTranscript()
    live.apply(LiveTurn(RealtimeTurn(order: 0, transcript: "hello", isFinal: false, speaker: nil)))
    #expect(live.partial == "hello")
    #expect(live.text.isEmpty)
    live.apply(LiveTurn(RealtimeTurn(order: 0, transcript: "Hello there.", isFinal: true, speaker: nil)))
    live.apply(LiveTurn(RealtimeTurn(order: 1, transcript: "how are", isFinal: false, speaker: nil)))
    #expect(live.text == "Hello there.")
    #expect(live.partial == "how are")
    live.apply(LiveTurn(RealtimeTurn(order: 1, transcript: "How are you?", isFinal: true, speaker: nil)))
    #expect(live.text == "Hello there.\n\nHow are you?")
    #expect(live.partial == nil)
  }

  @Test("with more than one speaker, a labelled paragraph per change of speaker")
  func liveSpeakers() {
    var live = LiveTranscript()
    live.apply(LiveTurn(RealtimeTurn(order: 0, transcript: "Hi.", isFinal: true, speaker: "A")))
    live.apply(LiveTurn(RealtimeTurn(order: 1, transcript: "Shall we start?", isFinal: true, speaker: "A")))
    live.apply(LiveTurn(RealtimeTurn(order: 2, transcript: "Sure.", isFinal: true, speaker: "B")))
    #expect(live.text == "Speaker A: Hi. Shall we start?\n\nSpeaker B: Sure.")
    // The same words, unlabelled: a paragraph per turn.
    #expect(live.plainText == "Hi.\n\nShall we start?\n\nSure.")
  }

  @Test("Turn messages decode; Begin and other types carry no turn")
  func realtimeEvents() throws {
    let turn = try JSONDecoder().decode(
      RealtimeTranscriber.Event.self,
      from: Data(
        #"{"type":"Turn","turn_order":3,"transcript":"Ship it","end_of_turn":true,"speaker_label":"B","words":[]}"#
          .utf8
      )
    )
    #expect(turn.turn == RealtimeTurn(order: 3, transcript: "Ship it", isFinal: true, speaker: "B"))
    let begin = try JSONDecoder().decode(
      RealtimeTranscriber.Event.self, from: Data(#"{"type":"Begin","id":"x","expires_at":1}"#.utf8)
    )
    #expect(begin.type == "Begin")
    #expect(begin.turn == nil)
  }

  @Test("speaker turns parse a labelled transcript, and refuse prose")
  func speakerTurnParsing() {
    #expect(
      SpeakerTurn.parse("Speaker A: Hi.\n\nSpeaker UNKNOWN: Hm.\n\nSpeaker ?: Who?") == [
        SpeakerTurn(speaker: "A", text: "Hi."), SpeakerTurn(speaker: "UNKNOWN", text: "Hm."),
        SpeakerTurn(speaker: nil, text: "Who?"),
      ])
    #expect(SpeakerTurn.parse("Speaker A: Hi.\n\nJust prose.").isEmpty)
    #expect(SpeakerTurn.parse("Plain words.").isEmpty)
  }

  @Test("a monologue that opens like a label stays prose: only a multi-speaker transcript is labelled")
  func speakerTurnParsingRefusesOneSpeaker() {
    // A one-speaker transcript is saved as plain text (`isMultiSpeaker`), so
    // these can only be what someone said, never turns to draw.
    #expect(SpeakerTurn.parse("Speaker notes: bring the slides.").isEmpty)
    #expect(SpeakerTurn.parse("Speaker one: hello.\n\nSpeaker one: again.").isEmpty)
  }

  @Test("live turns come out structured, grouped by speaker, and match the saved text")
  func liveSpeakerTurns() {
    var live = LiveTranscript()
    live.apply(LiveTurn(RealtimeTurn(order: 0, transcript: "Hi.", isFinal: true, speaker: "A")))
    live.apply(LiveTurn(RealtimeTurn(order: 1, transcript: "Ready?", isFinal: true, speaker: "A")))
    live.apply(LiveTurn(RealtimeTurn(order: 2, transcript: "Yes.", isFinal: true, speaker: "B")))
    #expect(
      live.speakerTurns == [SpeakerTurn(speaker: "A", text: "Hi. Ready?"), SpeakerTurn(speaker: "B", text: "Yes.")])
    #expect(SpeakerTurn.parse(live.text) == live.speakerTurns)
  }

  @Test("a re-sent final replaces the last settled turn rather than adding one")
  func finalResend() {
    var live = LiveTranscript()
    live.apply(LiveTurn(RealtimeTurn(order: 0, transcript: "hello", isFinal: true, speaker: nil)))
    live.apply(LiveTurn(RealtimeTurn(order: 0, transcript: "Hello.", isFinal: true, speaker: nil)))
    #expect(live.finals.map(\.transcript) == ["Hello."])
  }

  @Test("a re-sent final that was joined onto its speaker's turn is taken back out before its replacement goes in")
  func mergedFinalResend() {
    var live = LiveTranscript()
    live.apply(LiveTurn(RealtimeTurn(order: 0, transcript: "Yo.", isFinal: true, speaker: "B")))
    live.apply(LiveTurn(RealtimeTurn(order: 1, transcript: "Hi.", isFinal: true, speaker: "A")))
    live.apply(LiveTurn(RealtimeTurn(order: 2, transcript: "ready", isFinal: true, speaker: "A")))
    live.apply(LiveTurn(RealtimeTurn(order: 2, transcript: "Ready now?", isFinal: true, speaker: "A")))
    #expect(
      live.speakerTurns == [SpeakerTurn(speaker: "B", text: "Yo."), SpeakerTurn(speaker: "A", text: "Hi. Ready now?")])
    // Re-sent under the other speaker, it leaves A's turn and joins B's.
    live.apply(LiveTurn(RealtimeTurn(order: 2, transcript: "Ready?", isFinal: true, speaker: "B")))
    #expect(
      live.speakerTurns == [
        SpeakerTurn(speaker: "B", text: "Yo."), SpeakerTurn(speaker: "A", text: "Hi."),
        SpeakerTurn(speaker: "B", text: "Ready?"),
      ])
    #expect(live.text == "Speaker B: Yo.\n\nSpeaker A: Hi.\n\nSpeaker B: Ready?")
  }

  @Test("a second speaker relabels the turns so far, and a re-send that silences them unlabels them again")
  func speakerCountFlips() {
    var live = LiveTranscript()
    live.apply(LiveTurn(RealtimeTurn(order: 0, transcript: "Hi.", isFinal: true, speaker: "A")))
    live.apply(LiveTurn(RealtimeTurn(order: 1, transcript: "Ready?", isFinal: true, speaker: "A")))
    #expect(live.speakerTurns == [SpeakerTurn(speaker: nil, text: "Hi."), SpeakerTurn(speaker: nil, text: "Ready?")])
    live.apply(LiveTurn(RealtimeTurn(order: 2, transcript: "Yes.", isFinal: true, speaker: "B")))
    #expect(
      live.speakerTurns == [SpeakerTurn(speaker: "A", text: "Hi. Ready?"), SpeakerTurn(speaker: "B", text: "Yes.")])
    // The second speaker's only turn re-sent empty: one speaker again.
    live.apply(LiveTurn(RealtimeTurn(order: 2, transcript: " ", isFinal: true, speaker: "B")))
    #expect(live.speakerTurns == [SpeakerTurn(speaker: nil, text: "Hi."), SpeakerTurn(speaker: nil, text: "Ready?")])
    #expect(live.text == "Hi.\n\nReady?")
  }
}
