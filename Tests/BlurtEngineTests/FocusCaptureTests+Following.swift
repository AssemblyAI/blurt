import Testing

@testable import BlurtEngine

extension FocusCaptureTests {
  @Test(
    "The AX range read looks through horizontal spaces and stops at a line break or field end",
    arguments: [
      ("later", 1, "again "),
      ("\u{00A0}later", 2, "again"),
      (" \tlater", 3, "again"),
      (" \nnext", 2, "again."),
      (" ", 2, "again."),
      ("   ", 3, "again."),
    ])
  func followingRange(suffix: String, reads: Int, expected: String) {
    var lengths: [Int] = []
    let boundary = FocusCapture.followingBoundary { length in
      lengths.append(length)
      return length <= suffix.utf16.count ? String(suffix.prefix(length)) : nil
    }
    #expect(lengths == Array(1...reads))
    #expect(boundary.fitting("again.") == expected)
  }

  @Test("A caret at the start of the field sees the first word")
  func leadingCaret() {
    let end = FocusCapture.selectionEnd(location: 0, length: 0)
    #expect(end == 0)
    #expect(FocusCapture.followingBoundary(full: "world", end: end).fitting("Hello.") == "Hello ")
  }

  @Test("A selection must leave room for all three UTF-16 units of lookahead")
  func selectionLimit() {
    let lastEnd = Int.max - 3
    #expect(FocusCapture.selectionEnd(location: lastEnd - 1, length: 1) == lastEnd)
    #expect(FocusCapture.selectionEnd(location: lastEnd, length: 1) == nil)
  }

  @Test("The right boundary follows the selected UTF-16 range")
  func followingSelection() {
    let end = FocusCapture.selectionEnd(location: 2, length: 3)
    #expect(end == 5)
    #expect(FocusCapture.followingBoundary(full: "😀old.", end: end).fitting("next.") == "next")
    #expect(FocusCapture.followingBoundary(full: "😀old.", end: 2).fitting("next.") == "next ")
    for invalid in [nil, -1, 1, 6, 8] {
      #expect(FocusCapture.followingBoundary(full: "😀old.", end: invalid).fitting("next.") == "next.")
    }
    #expect(FocusCapture.selectionEnd(location: -1, length: 1) == nil)
    #expect(FocusCapture.selectionEnd(location: 1, length: -1) == nil)
    #expect(FocusCapture.selectionEnd(location: 2, length: .max) == nil)
  }

  @Test("Known remaining character count skips end-of-field reads and clamps mid-field lookahead to one read")
  func followingRangeWithKnownAvailable() {
    var reads: [Int] = []
    let atEnd = FocusCapture.followingBoundary(available: 0) { length in
      reads.append(length)
      return "x"
    }
    #expect(reads.isEmpty)
    #expect(atEnd.fitting("again.") == "again.")

    let midField = FocusCapture.followingBoundary(available: 12) { length in
      reads.append(length)
      return " la"
    }
    #expect(reads == [3])
    #expect(midField.fitting("again.") == "again")

    reads.removeAll()
    let shortTail = FocusCapture.followingBoundary(available: 2) { length in
      reads.append(length)
      return " x"
    }
    #expect(reads == [2])
    #expect(shortTail.fitting("again.") == "again")

    reads.removeAll()
    let fallback = FocusCapture.followingBoundary(available: 3) { length in
      reads.append(length)
      return length == 1 ? "x" : nil
    }
    #expect(reads == [3, 1])
    #expect(fallback.fitting("again.") == "again ")
  }
}
