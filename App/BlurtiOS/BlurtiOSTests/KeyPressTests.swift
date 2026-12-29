import Testing
import UIKit

@testable import BlurtiOSCore

/// The order keys type in, what each one sounds like, and the quotes they insert.
@Suite("Key presses")
struct KeyPressTests {
  private static func character(_ text: String) -> KeyPressOrder.Stroke {
    KeyPressOrder.Stroke(action: .character(text), choice: nil)
  }

  @Test("Overlapping keys type in the order they were pressed, whichever lifts first")
  func overlap() {
    var order = KeyPressOrder()
    #expect(order.typeWaiting() == nil)
    let first = order.begin(.character("t"), waits: true)
    #expect(!order.wasTyped(first))
    // The second finger lands: the first key types now.
    #expect(order.typeWaiting() == Self.character("t"))
    #expect(order.wasTyped(first))
    let second = order.begin(.character("h"), waits: true)
    // The second lifts first, then the first, which has nothing left to type.
    #expect(order.end(second) == Self.character("h"))
    #expect(order.end(first) == nil)
    #expect(order.typeWaiting() == nil)
  }

  @Test("A key pressed on its own types once, on lift")
  func single() {
    var order = KeyPressOrder()
    let press = order.begin(.space, waits: true)
    #expect(order.end(press) == KeyPressOrder.Stroke(action: .space, choice: nil))
    #expect(!order.wasTyped(press))
    #expect(order.typeWaiting() == nil)
  }

  @Test("An accent or flick under the finger survives being typed early, and never reaches the next key")
  func choices() {
    var order = KeyPressOrder()
    let accent = KeyPressOrder.Choice(text: "é", isExact: true)
    let held = order.begin(.character("e"), waits: true)
    order.choose(accent, for: held)
    #expect(order.typeWaiting() == KeyPressOrder.Stroke(action: .character("e"), choice: accent))
    let next = order.begin(.character("n"), waits: true)
    // The first finger still moves over its menu.
    order.choose(accent, for: held)
    #expect(order.end(next) == Self.character("n"))

    let flicked = order.begin(.character("k"), waits: true)
    order.choose(KeyPressOrder.Choice(text: "'", isExact: false), for: flicked)
    order.choose(nil, for: flicked)
    #expect(order.end(flicked) == Self.character("k"))
  }

  @Test("Keys that act on lift, and holds the field dropped, are not typed by the next press")
  func notWaiting() {
    var order = KeyPressOrder()
    let page = order.begin(.page(.numeric), waits: false)
    #expect(order.typeWaiting() == nil)
    #expect(order.end(page) == KeyPressOrder.Stroke(action: .page(.numeric), choice: nil))
    _ = order.begin(.space, waits: true)
    order.forgetWaiting()
    #expect(order.typeWaiting() == nil)
  }

  @Test("Return never fires early on overlapping key presses or page switches")
  func returnDoesNotFireEarly() {
    #expect(!KeyPressOrder.waitsForNextKey(.primary(.return)))
    #expect(!KeyPressOrder.waitsForNextKey(.primary(.send)))
    #expect(!KeyPressOrder.leavesWithPage(.primary(.return)))
    #expect(KeyPressOrder.waitsForNextKey(.character("a")))
    #expect(KeyPressOrder.waitsForNextKey(.space))
    #expect(KeyPressOrder.leavesWithPage(.character("5")))
    #expect(KeyPressOrder.leavesWithPage(.urlDomain))

    // Palm graze on Return followed by a letter tap and cancellation never emits Return.
    var order = KeyPressOrder()
    let grazedReturn = order.begin(.primary(.return), waits: KeyPressOrder.waitsForNextKey(.primary(.return)))
    #expect(order.typeWaiting() == nil)
    let letter = order.begin(.character("h"), waits: KeyPressOrder.waitsForNextKey(.character("h")))
    #expect(order.end(letter) == Self.character("h"))
    // Cancellation discards the Return stroke.
    _ = order.end(grazedReturn)
    #expect(!order.wasTyped(grazedReturn))

    // Deliberate rollover from last letter onto Return still types the letter first, then Return on lift.
    let lastLetter = order.begin(.character("o"), waits: KeyPressOrder.waitsForNextKey(.character("o")))
    #expect(order.typeWaiting() == Self.character("o"))
    let intentionalReturn = order.begin(.primary(.return), waits: KeyPressOrder.waitsForNextKey(.primary(.return)))
    #expect(order.end(lastLetter) == nil)
    #expect(order.end(intentionalReturn) == KeyPressOrder.Stroke(action: .primary(.return), choice: nil))
  }

  @Test("A key whose page is about to go types at once and not again on lift")
  func typedOnContact() {
    var order = KeyPressOrder()
    let press = order.begin(.character("5"), waits: true)
    #expect(order.typeNow(press) == Self.character("5"))
    #expect(order.typeNow(press) == nil)
    #expect(order.typeWaiting() == nil)
    #expect(order.end(press) == nil)
  }

  @Test("A letter takes the case in force when it types")
  func letterCase() {
    #expect(KeyboardCase.lowercased.applied(to: "H") == "h")
    #expect(KeyboardCase.uppercased.applied(to: "h") == "H")
    #expect(KeyboardCase.capsLocked.applied(to: "h") == "H")
    #expect(KeyboardCase.uppercased.applied(to: "'") == "'")
  }

  @Test("Letters, Delete and modifiers have the system keyboard's three sounds")
  func clicks() {
    for action: KeyboardAction in [.character("a"), .space, .urlDomain, .mic] {
      #expect(KeyClick(action).soundID == 1_104)
    }
    #expect(KeyClick(.backspace).soundID == 1_155)
    for action: KeyboardAction in [
      .shift, .capsLock, .tab, .primary(.return), .page(.numeric), .emoji, .nextKeyboard, .dismissKeyboard,
    ] {
      #expect(KeyClick(action).soundID == 1_156)
    }
  }

  @Test("Quotes open before a word and close after one")
  func quotes() {
    for before in [nil, "", "said ", "line\n", "(", "—"] {
      #expect(SmartQuotes.curled("\"", after: before) == "“")
      #expect(SmartQuotes.curled("'", after: before) == "‘")
    }
    for before in ["word", "Stop.", "6", "Why?)"] {
      #expect(SmartQuotes.curled("\"", after: before) == "”")
      #expect(SmartQuotes.curled("'", after: before) == "’")
    }
    #expect(SmartQuotes.curled("'", after: "“") == "‘")
    #expect(SmartQuotes.curled("\"", after: "‘") == "“")
    #expect(SmartQuotes.curled("\"", after: "“") == "”")
    #expect(SmartQuotes.curled("a", after: nil) == "a")
  }

  @Test("Fields that want straight quotes get them")
  func straightQuotes() {
    let proxy = FakeProxy()
    #expect(SmartQuotes.typed("\"", in: proxy) == "“")
    #expect(SmartQuotes.typed("'", in: proxy) == "‘")
    proxy.smartQuotesType = .no
    #expect(SmartQuotes.typed("\"", in: proxy) == "\"")
    #expect(SmartQuotes.typed("'", in: proxy) == "'")
    proxy.smartQuotesType = .yes
    proxy.keyboardType = .URL
    #expect(SmartQuotes.typed("\"", in: proxy) == "\"")
    proxy.keyboardType = .default
    proxy.textContentType = .password
    #expect(SmartQuotes.typed("\"", in: proxy) == "\"")
  }

  @Test("Smart dashes collapse -- to em-dash and ... to ellipsis in plain text")
  func smartDashesAndEllipsis() {
    let proxy = FakeProxy()
    proxy.before = "Wait-"
    let dash = SmartQuotes.collapsed("-", in: proxy)
    #expect(dash?.deleteCount == 1)
    #expect(dash?.replacement == "—")
    proxy.before = "Wait—"
    #expect(SmartQuotes.collapsed("-", in: proxy) == nil)
    proxy.before = "Wait.."
    let ellipsis = SmartQuotes.collapsed(".", in: proxy)
    #expect(ellipsis?.deleteCount == 2)
    #expect(ellipsis?.replacement == "…")
    proxy.before = "Wait."
    #expect(SmartQuotes.collapsed(".", in: proxy) == nil)
    proxy.before = "Wait-"
    proxy.smartDashesType = .no
    #expect(SmartQuotes.collapsed("-", in: proxy) == nil)
    proxy.smartDashesType = .default
    proxy.keyboardType = .URL
    #expect(SmartQuotes.collapsed("-", in: proxy) == nil)
    proxy.keyboardType = .default
    proxy.isSecureTextEntry = true
    #expect(SmartQuotes.collapsed("-", in: proxy) == nil)
  }

  @Test("Smart punctuation only collapses at an insertion point, not across a selection")
  func smartPunctuationWithSelection() {
    let proxy = FakeProxy()
    for (before, key, count, replacement) in [("Wait-", "-", 1, "—"), ("Wait..", ".", 2, "…")] {
      proxy.before = before
      proxy.after = " next"
      proxy.selected = "replace this"
      #expect(SmartQuotes.collapsed(key, in: proxy) == nil)
      // The normal insertion replaces only the selection and preserves both sides.
      proxy.insertText(SmartQuotes.typed(key, in: proxy))
      #expect(proxy.before == before + key)
      #expect(proxy.after == " next")
      #expect(proxy.selected == nil)
      proxy.before = before
      for selection in [nil, ""] as [String?] {
        proxy.selected = selection
        let collapsed = SmartQuotes.collapsed(key, in: proxy)
        #expect(collapsed?.deleteCount == count)
        #expect(collapsed?.replacement == replacement)
      }
    }
  }

  @Test("Double-space period only runs at an insertion point, not across a selection")
  @MainActor
  func doubleSpaceWithSelection() {
    let proxy = FakeProxy()
    proxy.before = "hello "
    proxy.selected = "world"
    #expect(!KeyboardAutoCase.shouldInsertPeriodOnDoubleSpace(in: proxy))
    for selection in [nil, ""] as [String?] {
      proxy.selected = selection
      #expect(KeyboardAutoCase.shouldInsertPeriodOnDoubleSpace(in: proxy))
    }
  }
}
