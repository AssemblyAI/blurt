import BlurtEngine
import Testing

@testable import BlurtiOSCore

@Suite("Style presets")
struct StylePresetTests {
  @Test("the phone allows 100 styles, and the three presets fit the store's caps")
  func fitTheCaps() {
    // The test host is the app, which configures the phone's limit at launch.
    #expect(StyleProfileStore.limit == 100)
    #expect(StylePreset.allCases.map(\.name) == ["Professional", "Casual", "Very Casual"])
    for preset in StylePreset.allCases {
      #expect(preset.name.count <= StyleProfileStore.nameLimit)
      #expect(preset.instructions.utf8.count <= StyleProfileStore.characterLimit)
    }
  }

  @Test("adding a preset appends it once; an added one is found by name, whatever its text became")
  func adding() throws {
    let added = try #require(StylePreset.casual.adding(to: []))
    #expect(added.profiles.map(\.name) == ["Casual"])
    #expect(added.style.instructions == StylePreset.casual.instructions)
    var edited = added.style
    edited.instructions = "my own words"
    let again = try #require(StylePreset.casual.adding(to: [edited]))
    #expect(again.profiles == [edited])
    #expect(again.style == edited)
    #expect(StylePreset.casual.added(in: [StyleProfile(name: "casual", instructions: "x")]) != nil)
  }

  @Test("Very Casual recognizes the original saved name")
  func legacyName() {
    let old = StyleProfile(name: "Ultracasual", instructions: "My own instructions.")
    #expect(StylePreset.ultracasual.added(in: [old]) == old)
  }

  @Test("a full list takes no new preset, but still finds one already added")
  func full() {
    let full = (0..<StyleProfileStore.limit).map { StyleProfile(name: "Style \($0)", instructions: "x") }
    #expect(StylePreset.professional.adding(to: full) == nil)
    let withPreset = Array(full.dropLast()) + [StyleProfile(name: "Professional", instructions: "x")]
    #expect(StylePreset.professional.adding(to: withPreset)?.profiles == withPreset)
  }

  @Test("summaries keep complete sentences and never change the editor text")
  func summary() {
    let long = String(repeating: "word ", count: 40)
    let profile = StyleProfile(name: "Brief", instructions: "Be concise. " + long)
    #expect(StylePreset.summary(for: profile) == "Be concise.")
    #expect(StylePreset.summary(for: StyleProfile(name: "Long", instructions: long)) == "Custom instructions")
    #expect(StylePreset.summary(for: StyleProfile(name: "Short", instructions: "Be brief.")) == "Be brief.")
    let casual = StyleProfile(name: "Friendly", instructions: StylePreset.casual.instructions)
    #expect(StylePreset.summary(for: casual) == StylePreset.casual.summary)
    #expect(profile.instructions.hasSuffix(long))
  }
}
