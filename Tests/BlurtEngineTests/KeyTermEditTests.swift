import AssemblyAI
import BlurtAssemblyAI
import Testing

@Suite("Key-term editing")
struct KeyTermEditTests {
  @Test("shared packs keep their order, skip existing spellings and respect deselections")
  func importing() {
    let edit = KeyTermEdit(" BLURT, Figma, Test, test, Swift", existing: ["Blurt"], excluding: ["Test"])
    #expect(edit.available == ["Figma", "Test", "Swift"])
    #expect(edit.additions == ["Figma", "Swift"])
    #expect(edit.remaining == KeyTerms.termCap - 1)
    #expect(!edit.overLimit)
    #expect(edit.warning == nil)
    #expect(edit.applying(to: ["Blurt", "swift"]) == ["Blurt", "swift", "Figma"])
    #expect(KeyTermEdit("blurt", existing: ["Blurt"]).alreadyAdded)
    #expect(!KeyTermEdit(" , ", existing: ["Blurt"]).alreadyAdded)
    #expect(!KeyTermEdit("New", excluding: ["New"]).alreadyAdded)
  }

  @Test("the double-space shortcut adds no period, and a typed one stays")
  func periodShortcut() {
    #expect(KeyTermEdit.undoingPeriodShortcut(from: "Xiaomi ", to: "Xiaomi. ") == "Xiaomi  ")
    #expect(KeyTermEdit.undoingPeriodShortcut(from: "Inc", to: "Inc.") == "Inc.")
    #expect(KeyTermEdit.undoingPeriodShortcut(from: "Inc.", to: "Inc. ") == "Inc. ")
    #expect(KeyTermEdit.undoingPeriodShortcut(from: "A, B ", to: "A, B. ") == "A, B  ")
    #expect(KeyTermEdit.undoingPeriodShortcut(from: "", to: ". ") == ". ")
  }

  @Test("an over-count selection can be reduced to fit and a concurrent add cannot overflow the list")
  func capacity() {
    let terms = (1..<KeyTerms.termCap).map { "term \($0)" }
    let edit = KeyTermEdit("One, Two", existing: terms)
    #expect(edit.overLimit)
    #expect(edit.warning?.contains("100 of 101") == true)
    let reduced = KeyTermEdit("One, Two", existing: terms, excluding: ["One"])
    #expect(!reduced.overLimit)
    #expect(reduced.warning == nil)
    let full = terms + ["Three"]
    #expect(reduced.applying(to: full) == full)
  }

  @Test("all editors warn about the same UTF-8 cutoff even below the term limit")
  func byteBudget() {
    let exact = String(repeating: "é", count: KeyTerms.characterCap / 2)
    #expect(KeyTermEdit(exact).warning == nil)
    let draft = KeyTermEdit(exact + ", extra")
    #expect(draft.warning?.contains("1 of 2") == true)
    let addition = KeyTermEdit("extra", existing: [exact])
    #expect(addition.warning == draft.warning)
    #expect(!addition.overLimit)
    #expect(addition.applying(to: [exact]) == [exact, "extra"])
  }
}
