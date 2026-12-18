import Testing

@testable import BlurtEngine

@Suite("Dictating over a selection", .timeLimit(.minutes(1)))
struct DictationReplacementTests {
  @Test(
    "The paste fits the rest of the sentence while history keeps the original dictation",
    arguments: [
      ("before", " Monday.", "after.", "after"),
      ("before ", "Monday.", "right after.", "right after "),
      ("around", " 5 pm.", "just before.", "just before"),
      ("this", " afternoon.", "next Monday.", "next Monday"),
      ("early", "  tomorrow.", "much later.", "much later"),
      ("early", ", please.", "very early.", "very early"),
      ("today", ".", "next week.", "next week"),
      ("today.", " Monday works too.", "next week.", "next week."),
      ("today", "\nMonday works too.", "next week.", "next week."),
      ("today", "", "next week.", "next week."),
    ])
  func replacement(selected: String, suffix: String, transcript: String, expected: String) async {
    let prior = "Let's meet "
    var field = FocusedFieldContext(
      priorText: prior, selectedText: selected, windowTitle: nil, fieldLabel: nil, security: .ordinary
    )
    let end = FocusCapture.selectionEnd(location: prior.utf16.count, length: selected.utf16.count)
    field.following = FocusCapture.followingBoundary(full: prior + selected + suffix, end: end)
    let fixture = makeSession(mode: .transcript(transcript), field: field)

    await fixture.session.dictate()

    #expect(await fixture.injector.inserted == [expected])
    #expect(await fixture.session.recentDictations.entries.map(\.text) == [transcript])
  }
}
