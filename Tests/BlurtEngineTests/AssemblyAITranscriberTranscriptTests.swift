import Foundation
import NaturalLanguage
import Testing

@testable import AssemblyAI
@testable import BlurtAssemblyAI
@testable import BlurtEngine

/// Which transcript gets pasted: `AssemblyAITranscriber.chooseTranscript`,
/// pure, over the measured shapes of the route's rewrite.
@Suite("AssemblyAITranscriber: which transcript gets pasted")
struct AssemblyAITranscriberTranscriptTests {
  @Test("the rewrite is pasted only over spoken words: no speech means nothing, whatever the model wrote")
  func chooseTranscript() {
    let instruction = "No grammatical fixes ever. Just dictate."
    #expect(AssemblyAITranscriber.chooseTranscript(verbatim: "", rewrite: instruction, enhanced: true).isEmpty)
    #expect(AssemblyAITranscriber.chooseTranscript(verbatim: "  \n", rewrite: instruction, enhanced: true) == "  \n")
    #expect(
      AssemblyAITranscriber.chooseTranscript(verbatim: "hello there", rewrite: "Hello there.", enhanced: true)
        == "Hello there.")
    #expect(
      AssemblyAITranscriber.chooseTranscript(verbatim: "hello there", rewrite: nil, enhanced: true) == "hello there")
    #expect(
      AssemblyAITranscriber.chooseTranscript(verbatim: "hello there", rewrite: " ", enhanced: true) == "hello there")
    #expect(
      AssemblyAITranscriber.chooseTranscript(verbatim: "hello there", rewrite: "Hello there.", enhanced: false)
        == "hello there")
  }

  @Test("A name tag restores only the first word's capital in a continuation")
  func nameTags() {
    // Exercise the casing rule independently of the installed English language model.
    func result(_ tag: NLTag?) -> String {
      AssemblyAITranscriber.preservingName(in: "jordan arrived!", original: "Jordan arrived.") { _ in tag }
    }
    for tag in [NLTag.personalName, .placeName, .organizationName] {
      #expect(result(tag) == "Jordan arrived!")
    }
    #expect(result(.otherWord) == "jordan arrived!")
    #expect(result(nil) == "jordan arrived!")
  }

  @Test("Only a fallback from an enhanced rewrite warrants a diagnostic")
  func rewriteFallback() throws {
    func reason(
      _ fields: [String: String], chosen: String = "Hi", enhanced: Bool = true
    ) throws -> AssemblyAITranscriber.RewriteFallback? {
      var body = fields
      body["text"] = "Hi"
      let response = try JSONDecoder().decode(DictationResponse.self, from: json(body))
      return AssemblyAITranscriber.RewriteFallback(response: response, chosen: chosen, enhanced: enhanced)
    }

    #expect(try reason(["llm_error": "timeout"]) == .unavailable("timeout"))
    #expect(try reason(["llm_response": "."]) == .rejected)
    #expect(try reason(["llm_response": " "]) == nil)
    #expect(try reason(["llm_response": "Hi"]) == nil)
    #expect(try reason(["llm_response": "Hi!"], chosen: "Hi!") == nil)
    #expect(try reason(["llm_response": "Hi!"], enhanced: false) == nil)
  }

  @Test("a rewrite that reads the instruction back, or says nothing, loses to the verbatim transcript")
  func chooseTranscriptOverAnEcho() {
    let style = "No grammatical fixes ever. Just dictate what I say."
    let instruction = CleanupInstruction.sendable(appending: style)
    // Measured against the route on 2026-11-05: "Yeah." → the style text, "Um." → ".".
    #expect(
      AssemblyAITranscriber.chooseTranscript(
        verbatim: "Yeah.", rewrite: style, enhanced: true, instruction: instruction
      )
        == "Yeah.")
    #expect(
      AssemblyAITranscriber.chooseTranscript(verbatim: "Um.", rewrite: ".", enhanced: true, instruction: instruction)
        == "Um.")
    #expect(
      AssemblyAITranscriber.chooseTranscript(
        verbatim: "Yeah.", rewrite: "Sure. \(style) Done.", enhanced: true, instruction: instruction
      ) == "Yeah.")
    // Speech is still rewritten, and the switch off still pastes the words as spoken.
    #expect(
      AssemblyAITranscriber.chooseTranscript(
        verbatim: "um so lunch tomorrow works",
        rewrite: "Lunch tomorrow works.",
        enhanced: true,
        instruction: instruction
      ) == "Lunch tomorrow works.")
    #expect(
      AssemblyAITranscriber.chooseTranscript(
        verbatim: "Yeah.", rewrite: style, enhanced: false, instruction: instruction
      )
        == "Yeah.")
  }
}
