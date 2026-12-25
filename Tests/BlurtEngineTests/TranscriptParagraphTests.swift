import Foundation
import Testing

@testable import BlurtEngine

@Suite("Structured transcript paragraphs")
struct TranscriptParagraphTests {
  @Test("task owners and hanging prefixes use absolute UTF-16 offsets after emoji and CRLF")
  func owners() {
    let text = "Intro 👋\r\n- [ ] Ship — Zoë\n• 🧑🏽‍💻 — Review\n- Unassigned"
    let lines = TranscriptParagraph.parse(text, facet: .actionItems)
    #expect(
      lines.map(\.range)
        == text.split(whereSeparator: \.isNewline).map { NSRange($0.startIndex..<$0.endIndex, in: text) })
    #expect(
      lines.map(\.kind) == [
        .body,
        .bullet(marker: "- [ ] ", owner: text.range(of: "Zoë").map { NSRange($0, in: text) }, taskPrefix: nil),
        .bullet(
          marker: "• ",
          owner: text.range(of: "🧑🏽‍💻").map { NSRange($0, in: text) },
          taskPrefix: text.range(of: "• 🧑🏽‍💻 — ").map { NSRange($0, in: text) }
        ),
        .bullet(marker: "- ", owner: nil, taskPrefix: nil),
      ])
    #expect(
      TranscriptParagraph.parse("• One — Two", facet: .keyPoints).first?.kind
        == .bullet(
          marker: "• ", owner: nil, taskPrefix: nil
        ))
  }

  @Test("only the owner is emphasized when the task contains an em dash")
  func ownersWithDashes() throws {
    let text =
      "Intro 👋\r\n- [ ] Send the draft — include the figures — Zoë"
      + "\n• 🧑🏽‍💻 — Send the draft — include the figures"
    let lines = TranscriptParagraph.parse(text, facet: .actionItems)
    try #require(lines.count == 3)
    guard case let .bullet(checklistMarker, checklistOwner, checklistPrefix) = lines[1].kind,
      case let .bullet(roundMarker, roundOwner, roundPrefix) = lines[2].kind
    else {
      Issue.record("Expected both action items to be bullets")
      return
    }
    #expect(checklistMarker == "- [ ] ")
    #expect(checklistOwner == text.range(of: "Zoë").map { NSRange($0, in: text) })
    #expect(checklistPrefix == nil)
    #expect(roundMarker == "• ")
    #expect(roundOwner == text.range(of: "🧑🏽‍💻").map { NSRange($0, in: text) })
    #expect(roundPrefix == text.range(of: "• 🧑🏽‍💻 — ").map { NSRange($0, in: text) })
  }

  @Test("speaker labels emphasize only the short prefix ending at the colon")
  func speakers() {
    let label = "👋 Zoë:"
    let text = label + " Meet at 4:30."
    for facet in [TranscriptFacet.speakerQuotes, .speakerSummary] {
      #expect(
        TranscriptParagraph.parse(text, facet: facet).first?.kind
          == .heading(label: NSRange(location: 0, length: label.utf16.count), startsGroup: true))
      let long = String(repeating: "A", count: 50) + ": speech"
      #expect(TranscriptParagraph.parse(long, facet: facet).first?.kind == .body)
    }
  }

  @Test("A speaker label includes its colon in the 50-character limit. Other headings allow 60 characters.")
  func headingLimits() {
    let label = String(repeating: "A", count: 49) + ":"
    let heading = String(repeating: "B", count: 60)
    let speaker = TranscriptParagraph.parse(label + " Hello", facet: .speakerQuotes)
    #expect(speaker.first?.kind == .heading(label: NSRange(location: 0, length: 50), startsGroup: true))
    let notes = TranscriptParagraph.parse(heading + "\nBody.", facet: .meetingNotes)
    #expect(notes.first?.kind == .heading(label: NSRange(location: 0, length: 60), startsGroup: true))
    #expect(TranscriptParagraph.parse(heading + "x\nBody.", facet: .meetingNotes).first?.kind == .body)
  }

  @Test("blank lines restart groups, final lines and sentences remain body text")
  func headings() throws {
    let text = "People\nAlice.\nOther:\nBob\n\nPlaces\nLondon"
    let lines = TranscriptParagraph.parse(text, facet: .namedEntities)
    try #require(lines.count == 6)
    #expect(
      lines.map(\.kind) == [
        .heading(label: lines[0].range, startsGroup: true), .body,
        .heading(label: lines[2].range, startsGroup: false), .body,
        .heading(label: lines[4].range, startsGroup: true), .body,
      ])
    #expect(TranscriptParagraph.parse(text, facet: .keyPoints).allSatisfy { $0.kind == .body })
    #expect(TranscriptParagraph.parse("Agenda", facet: .meetingNotes).first?.kind == .body)
    let notes = TranscriptParagraph.parse("Intro.\nDecisions\nNone.", facet: .meetingNotes)
    #expect(notes.map(\.kind) == [.body, .heading(label: NSRange(location: 7, length: 9), startsGroup: false), .body])
  }
}
