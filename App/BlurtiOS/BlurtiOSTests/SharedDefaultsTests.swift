import Foundation
import Synchronization
import Testing

@testable import BlurtiOSCore

@Suite("Shared defaults")
@MainActor
struct SharedDefaultsTests {
  /// How many signals each of two stores' observers heard.
  nonisolated private final class Heard: Sendable {
    let mine = Mutex(0)
    let theirs = Mutex(0)
  }

  /// This test's own App Group: a fresh scratch suite each test, since
  /// Swift Testing runs every test on a new instance of the suite.
  let store = SharedStore.scratch()

  @Test("a payload round-trips through the App Group; unreadable or removed is nothing")
  func payloads() {
    let choice = StyleChoice(id: "casual")
    store.styleChoice = choice
    #expect(store.styleChoice == choice)
    unsafe store.defaults.set(Data("not json".utf8), forKey: BlurtShared.Key.styleChoice)
    #expect(store.styleChoice == nil)
    store.styleChoice = choice
    store.remove(forKey: BlurtShared.Key.styleChoice)
    #expect(store.styleChoice == nil)
  }

  @Test("haptics play until Settings turns them off, and again once it turns them back on")
  func hapticFeedback() {
    #expect(store.hapticFeedback)
    for isOn in [false, true] {
      unsafe store.defaults.set(isOn, forKey: BlurtShared.Key.hapticFeedback)
      #expect(unsafe SharedStore(defaults: store.defaults).hapticFeedback == isOn)
    }
  }

  @Test("the phone's word list reaches the app: written and timestamped")
  func lexicon() throws {
    let entries = [
      LexiconEntry(userInput: "Neil Bisht", documentText: "Neil Bisht"),
      LexiconEntry(userInput: "omw", documentText: "On my way!"),
    ]
    let before = Date()
    KeyboardLexicon.handOver(entries, to: store)
    let after = Date()
    let stored = store.read([LexiconEntry].self, forKey: BlurtShared.Key.lexicon)
    #expect(stored?.map(\.documentText) == ["Neil Bisht", "On my way!"])
    #expect(stored?.map(\.isName) == [true, false])
    // Stamped by the store itself, however long the call took.
    let refreshed = try #require(store.lexiconRefreshedAt)
    #expect(before...after ~= refreshed)
  }

  @Test("a scratch store is its own: another sees none of its records, and hears none of its signals")
  func scratchIsolated() async {
    let other = SharedStore.scratch()
    store.keyTerms = ["Blurt"]
    #expect(other.keyTerms.isEmpty)
    let sameSuite = unsafe (store.defaults === other.defaults)
    #expect(!sameSuite)
    let livePrefix = unsafe SharedStore(defaults: store.defaults).signalPrefix
    #expect(livePrefix.isEmpty, "`live`'s: the two processes' names as is")
    #expect(store.signalPrefix != other.signalPrefix && !store.signalPrefix.isEmpty)
    let heard = Heard()
    let mine = store.observe(BlurtShared.Signal.styles) { heard.mine.withLock { $0 += 1 } }
    let theirs = other.observe(BlurtShared.Signal.styles) { heard.theirs.withLock { $0 += 1 } }
    store.post(BlurtShared.Signal.styles)
    #expect(await until { heard.mine.withLock { $0 } == 1 })
    let theirsHeard = heard.theirs.withLock { $0 }
    #expect(theirsHeard == 0)
    withExtendedLifetime((mine, theirs)) {
      // Nothing to run: this only keeps both observers alive to here.
    }
  }

  @Test("a contact name has both sides equal; a text replacement does not")
  func lexiconEntries() {
    #expect(LexiconEntry(userInput: "Neil Bisht", documentText: "Neil Bisht").isName)
    #expect(!LexiconEntry(userInput: "omw", documentText: "On my way!").isName)
  }
}
