import Foundation
import Testing

@testable import BlurtEngine

/// Both sides, against an isolated defaults suite like every other store's. This
/// store *does* write (the JSON shape is its business — see the type's note on
/// the encoded-value exception), so each case drives the setter rather than
/// poking the slot, except where the point is what an untouched or pre-profiles
/// install reads back as. The combination with the base cleanup instruction stays
/// `CleanupInstructionTests`' job, and the per-profile limit is pinned there
/// (`styleLimitIsAnEditorBound`).
@Suite("StyleProfileStore")
struct StyleProfileStoreTests {
  /// The two-profile list most cases start from. A property, so each test (a fresh
  /// instance of this suite) gets its own profiles and ids.
  private let casualAndFormal = [
    StyleProfile(name: "Casual", instructions: "keep it breezy"),
    StyleProfile(name: "Formal", instructions: "no contractions"),
  ]

  private func makeStore() -> StyleProfileStore {
    StyleProfileStore(defaults: freshDefaults())
  }

  /// A store whose defaults hold only the pre-profiles single field, which is
  /// exactly what an install that never saw this feature looks like.
  private func makeLegacyStore(_ legacy: String) -> StyleProfileStore {
    let defaults = freshDefaults()
    defaults.set(legacy, forKey: StyleProfileStore.legacyDefaultsKey)
    return StyleProfileStore(defaults: defaults)
  }

  @Test("an untouched install has no profiles and sends no instructions")
  func unsetIsEmpty() {
    let store = makeStore()
    #expect(store.profiles.isEmpty)
    #expect(store.profile(for: nil) == nil)
    #expect(store.profile(for: nil)?.appendedInstructions == nil)
  }

  /// The whole reason this store owns the encoding: ids, names, text and order
  /// all have to survive the JSON round trip, or a rename would deactivate a
  /// profile and a reorder would move the buttons.
  @Test("profiles round-trip through defaults, in order")
  func profilesRoundTrip() {
    let store = makeStore()
    let written = [
      StyleProfile(name: "Casual", instructions: "keep it breezy"),
      StyleProfile(name: "Formal", instructions: "no contractions"),
    ]
    store.profiles = written
    #expect(store.profiles == written)
  }

  /// The read-side migration. No list plus a non-blank legacy field reads as one
  /// active profile named "Custom" holding that text — with a *fixed* id, so two
  /// reads name the same profile.
  @Test("the legacy field reads as one active profile named Custom")
  func legacyFieldMigratesOnRead() throws {
    let store = makeLegacyStore("  always write in lowercase \n")
    let profile = try #require(store.profiles.first)
    #expect(store.profiles.count == 1)
    #expect(profile.name == StyleProfileStore.legacyProfileName)
    #expect(profile.id == StyleProfileStore.legacyProfileID)
    #expect(profile.instructions == "always write in lowercase")
    #expect(store.profile(for: nil) == profile)
    #expect(store.profile(for: nil)?.appendedInstructions == "always write in lowercase")
  }

  /// A cleared or space-padded legacy field must not conjure an empty profile —
  /// it means "this user never set a style", same as an absent key.
  @Test("a blank legacy field migrates nothing", arguments: ["", "   \n "])
  func blankLegacyFieldMigratesNothing(legacy: String) {
    #expect(makeLegacyStore(legacy).profiles.isEmpty)
  }

  /// Once a list exists it is the whole answer, including when it is empty:
  /// deleting every profile must not resurrect text the user last saw years ago.
  @Test("a stored list shadows the legacy field, even when empty")
  func storedListShadowsLegacy() {
    let defaults = freshDefaults()
    defaults.set("always write in lowercase", forKey: StyleProfileStore.legacyDefaultsKey)
    let store = StyleProfileStore(defaults: defaults)
    store.profiles = []
    #expect(store.profiles.isEmpty)
    #expect(store.profile(for: nil)?.appendedInstructions == nil)
  }

  @Test("writing more than the limit keeps the first profiles")
  func writeTrimsToTheProfileLimit() {
    let store = makeStore()
    store.profiles = (1...StyleProfileStore.profileLimit + 3).map { index in
      StyleProfile(name: "Style \(index)", instructions: "instruction \(index)")
    }
    #expect(store.profiles.count == StyleProfileStore.profileLimit)
    #expect(store.profiles.last?.name == "Style \(StyleProfileStore.profileLimit)")
  }

  @Test("a host's own limit keeps more profiles than Blurt's four; Blurt's stays four")
  func hostLimitSetsTheCap() {
    let ten = (1...10).map { StyleProfile(name: "Style \($0)", instructions: "instruction \($0)") }
    #expect(StyleProfileStore.normalized(ten, limit: 100).count == 10)
    #expect(StyleProfileStore.normalized(ten, limit: StyleProfileStore.profileLimit).count == 4)
    #expect(HostIdentity.blurt.styleProfileLimit == StyleProfileStore.profileLimit)
    #expect(StyleProfileStore.profileLimit == 4)
  }

  /// The cap is per profile because only one profile is ever sent. Both are
  /// trimmed to the full budget even though their sum is far over it — a sum that
  /// would matter only if they were concatenated, which is precisely what this
  /// store must never do.
  @Test("each profile's instructions are trimmed to the byte budget")
  func writeTrimsEachInstructionToTheBudget() {
    let store = makeStore()
    let oversized = String(repeating: "x", count: StyleProfileStore.characterLimit + 100)
    store.profiles = [
      StyleProfile(name: "One", instructions: oversized),
      StyleProfile(name: "Two", instructions: oversized),
    ]
    for profile in store.profiles {
      #expect(profile.instructions.utf8.count == StyleProfileStore.characterLimit)
    }
  }

  /// Names bound the main window's fixed-width buttons, and a nameless profile
  /// would render a button with nothing on it.
  @Test("names are trimmed to the name limit and never left blank")
  func writeNormalizesNames() {
    let store = makeStore()
    store.profiles = [
      StyleProfile(
        name: String(repeating: "n", count: StyleProfileStore.nameLimit + 10), instructions: "a"
      ),
      StyleProfile(name: "   ", instructions: "b"),
    ]
    #expect(store.profiles.first?.name.count == StyleProfileStore.nameLimit)
    #expect(store.profiles.last?.name == StyleProfileStore.fallbackName)
  }

  /// The load-bearing one: the request carries the active profile's text and
  /// nothing else. A join of all three would exceed the API's instruction cap and
  /// 400 the whole dictation.
  @Test("only the active profile's instructions are returned")
  func onlyTheActiveProfileIsSent() throws {
    let store = makeStore()
    let profiles = [
      StyleProfile(name: "Casual", instructions: "keep it breezy"),
      StyleProfile(name: "Formal", instructions: "no contractions"),
      StyleProfile(name: "Terse", instructions: "cut every adjective"),
    ]
    store.profiles = profiles
    store.activate(profiles[1])

    #expect(store.profile(for: nil) == profiles[1])
    let sent = try #require(store.profile(for: nil)?.appendedInstructions)
    #expect(sent == "no contractions")
    #expect(!sent.contains("keep it breezy"))
    #expect(!sent.contains("cut every adjective"))
  }

  /// A style stays selected until the user picks another — nothing snaps it back
  /// — and the pointer survives an unrelated edit to the list.
  @Test("the active choice is sticky across a list edit")
  func activeChoiceIsSticky() {
    let store = makeStore()
    let profiles = casualAndFormal
    store.profiles = profiles
    store.activate(profiles[1])
    store.profiles = profiles + [StyleProfile(name: "Terse", instructions: "cut adjectives")]
    #expect(store.profile(for: nil)?.appendedInstructions == "no contractions")
  }

  /// Selecting Default (`activateDefault`)
  /// is the base styling: no profile is active and nothing is appended —
  /// distinct from "never chose", which falls back to the first profile. As
  /// sticky as a profile choice, and reversible by one.
  @Test("Default sends no instructions until another style is clicked")
  func defaultChoiceSendsNothingAndSticks() {
    let store = makeStore()
    let profiles = casualAndFormal
    store.profiles = profiles
    store.activate(profiles[1])
    store.activateDefault()
    #expect(store.profile(for: nil) == nil)
    #expect(store.profile(for: nil)?.appendedInstructions == nil)
    // Sticky: an unrelated list edit doesn't un-choose it...
    store.profiles = profiles + [StyleProfile(name: "Terse", instructions: "cut adjectives")]
    #expect(store.profile(for: nil)?.appendedInstructions == nil)
    // ...and only clicking a style does.
    store.activate(profiles[0])
    #expect(store.profile(for: nil)?.appendedInstructions == "keep it breezy")
  }

  /// The upgrade path and the Default button together: a legacy user's
  /// migrated "Custom" profile is active because their pointer is *unset*, so
  /// unset and the Default sentinel must stay two different states — reading
  /// unset as the sentinel would switch every upgrading user's styling off
  /// silently.
  @Test("Default is an explicit choice, not what a migrated install starts on")
  func defaultIsDistinctFromUnsetOnALegacyInstall() {
    let store = makeLegacyStore("always write in lowercase")
    #expect(store.profile(for: nil)?.appendedInstructions == "always write in lowercase")
    store.activateDefault()
    #expect(store.profile(for: nil)?.appendedInstructions == nil)
  }

  /// Never chosen, or naming a profile the user has since deleted: fall back to
  /// the first defined one rather than silently sending no style at all.
  @Test("an unset or stale active pointer falls back to the first profile")
  func activeFallsBackToTheFirstProfile() {
    let store = makeStore()
    let profiles = casualAndFormal
    store.profiles = profiles
    // Nothing chosen yet.
    #expect(store.profile(for: nil)?.appendedInstructions == "keep it breezy")
    // Chosen, then deleted out from under the pointer.
    store.activate(profiles[1])
    store.profiles = [profiles[0]]
    #expect(store.profile(for: nil)?.appendedInstructions == "keep it breezy")
  }

  /// A hand-edited list can hold two profiles under one id. The pointer then
  /// names the first of them, the same one `save(_:)` edits, so the style in
  /// effect is the one the editor changes.
  @Test("an active id two profiles share selects the first of them")
  func sharedIDSelectsTheFirst() {
    let store = makeStore()
    let shared = UUID()
    store.profiles = [
      StyleProfile(name: "Other", instructions: "other"),
      StyleProfile(id: shared, name: "Earlier", instructions: "earlier"),
      StyleProfile(id: shared, name: "Later", instructions: "later"),
    ]
    store.activate(store.profiles[1])
    #expect(store.profile(for: nil)?.name == "Earlier")
    #expect(store.profile(for: shared.uuidString)?.name == "Earlier")
  }

  /// Blank text in the active profile means "send the base instruction
  /// untouched", not an empty suffix — the same rule the single field had.
  @Test("blank instructions in the active profile send nothing", arguments: ["", "  \n "])
  func blankActiveInstructionsSendNothing(instructions: String) {
    let store = makeStore()
    store.profiles = [StyleProfile(name: "Empty", instructions: instructions)]
    #expect(store.profile(for: nil)?.appendedInstructions == nil)
  }

  /// A stored value that will not decode reads as no profiles. Deliberately not
  /// the legacy fallback: a list exists, so reviving the pre-profiles text would
  /// be a surprising resurrection rather than a migration.
  @Test("an undecodable stored list reads as no profiles")
  func corruptStoredListReadsAsEmpty() {
    let defaults = freshDefaults()
    defaults.set("not json", forKey: StyleProfileStore.defaultsKey)
    defaults.set("always write in lowercase", forKey: StyleProfileStore.legacyDefaultsKey)
    #expect(StyleProfileStore(defaults: defaults).profiles.isEmpty)
  }
}
