import Foundation
import Testing

@testable import BlurtiOSCore

@Suite("Holding Backspace")
@MainActor
struct BackspaceRepeatTests {
  private let proxy = FakeProxy()

  private func tick(_ hold: inout BackspaceRepeat) -> Int {
    var sent = 0
    let edited = hold.tick(in: proxy) { count in
      sent += count
      proxy.before = String(proxy.before.dropLast(count))
    }
    #expect(edited == (sent > 0))
    return sent
  }

  private func afterCharacters() -> BackspaceRepeat {
    var hold = BackspaceRepeat(document: proxy.documentIdentifier)
    let before = proxy.before
    for _ in 0..<20 {
      #expect(tick(&hold) == 1)
      #expect(tick(&hold) == 0)
    }
    proxy.before = before
    return hold
  }

  @Test("A hold changes from single characters to pairs. A fresh press starts over")
  func cadence() {
    proxy.before = "one two three four five"
    var hold = afterCharacters()
    #expect(tick(&hold) == " four five".count)
    for _ in 0..<6 { #expect(tick(&hold) == 0) }
    #expect(tick(&hold) == " two three".count)
    hold = BackspaceRepeat(document: proxy.documentIdentifier)
    #expect(tick(&hold) == 1)
  }

  @Test("Word boundaries from the system keyboard probe")
  func words() {
    for (prefix, erased) in [
      ("The quick brown", " fox ju"), ("right?", " Yes!  The"), ("coffee.", " We’re already"),
      ("the answer", " check-in? "), ("hello", " Ok!!    las"), ("earlier", " 🏓👩🏽‍🌾 "),
      ("earlier", " 1234567890 ..."), ("today", " how’s your "), ("first\n", "one"), ("", "I"),
      ("hi", "\n"), ("", "two words"), ("hello world  ", " test one"), ("hi\n", "  "), ("hi\n", "   "),
    ] {
      var hold = afterCharacters()
      proxy.before = prefix + erased
      #expect(tick(&hold) == erased.count)
      #expect(proxy.before == prefix, "Deleting from \(prefix + erased)")
    }
  }

  @Test("A sentence boundary can hide the second word until the next live repeat")
  func sentence() {
    proxy.hidesEmptyContext = true
    var hold = afterCharacters()
    proxy.before = "We’re"
    #expect(tick(&hold) == " We’re".count)
    proxy.before = "a coffee."
    var switched = hold
    #expect(tick(&hold) == " coffee.".count)
    #expect(proxy.before == "a")
    for _ in 0..<5 { #expect(tick(&hold) == 0) }

    proxy.before = "Other field."
    proxy.documentIdentifier = UUID()
    #expect(tick(&switched) == 0)
    #expect(proxy.before == "Other field.")
  }

  @Test("A selection, a private field or absent context only sends a single delete")
  func restricted() {
    var hold = afterCharacters()
    #expect(tick(&hold) == 1)
    proxy.before = "do not remove this"
    proxy.selected = "just this"
    hold = afterCharacters()
    #expect(tick(&hold) == 1)
    proxy.selected = nil
    proxy.isSecureTextEntry = true
    hold = afterCharacters()
    #expect(tick(&hold) == 1)
  }

  @Test("A fresh hold has not repeated, waits for no sentence and starts half a second in")
  func fresh() {
    proxy.hidesEmptyContext = true
    proxy.before = "Wait.."
    var hold = BackspaceRepeat(document: proxy.documentIdentifier)
    #expect(!hold.hasRepeated)
    #expect(tick(&hold) == 1)
    #expect(hold.hasRepeated)
    #expect(tick(&hold) == 0)
    #expect(abs(BackspaceRepeat.delay + BackspaceRepeat.interval - 0.5) < 0.001)
  }

  @Test("Only a hidden sentence is awaited, once, and never into a selection")
  func awaiting() {
    proxy.hidesEmptyContext = true
    var hold = afterCharacters()
    proxy.before = "We’re"
    #expect(tick(&hold) == " We’re".count)
    var selecting = hold
    proxy.before = "a coffee."
    #expect(tick(&hold) == " coffee.".count)
    proxy.before = "More."
    #expect(tick(&hold) == 0)

    proxy.before = "a coffee."
    proxy.selected = "coffee"
    #expect(tick(&selecting) == 0)
    proxy.selected = nil

    // A word that empties a visible field hides nothing to wait for.
    proxy.hidesEmptyContext = false
    proxy.before = "Go"
    hold = afterCharacters()
    #expect(tick(&hold) == "Go".count)
    proxy.hidesEmptyContext = true
    proxy.before = "Done."
    #expect(tick(&hold) == 0)
  }

  @Test("A selection the host makes mid-edit stops the hold at that word")
  func selectionMidEdit() {
    proxy.hidesEmptyContext = true
    for (text, erased) in [("one two", " two"), ("Word", "Word")] {
      proxy.selected = nil
      proxy.before = text
      var hold = afterCharacters()
      var sent = 0
      _ = hold.tick(in: proxy) { count in
        sent += count
        proxy.before = String(proxy.before.dropLast(count))
        proxy.selected = "picked"
      }
      #expect(sent == erased.count, "Deleting from \(text)")
    }
  }
}
