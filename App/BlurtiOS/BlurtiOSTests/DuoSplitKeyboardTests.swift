import BlurtiOSCore
import CoreFoundation
import Testing
import UIKit

@Suite("iPhone Duo split keyboard")
struct DuoSplitKeyboardTests {
  @Test("resolves unfolded iPhone Duo as phoneDuo and folded Duo or standard iPhone as phone")
  func deviceResolution() {
    #expect(KeyboardDevice.resolve(idiom: .phone, screenSize: CGSize(width: 402, height: 874)) == .phone)
    #expect(KeyboardDevice.resolve(idiom: .phone, screenSize: CGSize(width: 466, height: 678)) == .phone)
    #expect(KeyboardDevice.resolve(idiom: .phone, screenSize: CGSize(width: 678, height: 466)) == .phone)
    #expect(KeyboardDevice.resolve(idiom: .phone, screenSize: CGSize(width: 669, height: 951)) == .phoneDuo)
    #expect(KeyboardDevice.resolve(idiom: .phone, screenSize: CGSize(width: 951, height: 669)) == .phoneDuo)
    // The short side decides, from the threshold itself.
    #expect(KeyboardDevice.resolve(idiom: .phone, screenSize: CGSize(width: 600, height: 900)) == .phoneDuo)
    #expect(KeyboardDevice.resolve(idiom: .phone, screenSize: CGSize(width: 599, height: 900)) == .phone)
    #expect(
      KeyboardDevice.resolve(
        idiom: .phone,
        screenSize: CGSize(width: 466, height: 678),
        hasDivisionRegion: true
      ) == .phoneDuo
    )
  }

  @Test(
    "builds split rows for all pages with and without an in-row globe",
    arguments: [KeyboardPage.alphabetic, .numeric, .symbolic, .numberPad], [false, true])
  func splitPages(page: KeyboardPage, globe: Bool) {
    let layout = KeyboardLayoutSpec.build(
      KeyboardLayoutSpec.Request(
        device: .phoneDuo,
        isLandscape: true,
        page: page,
        keyboardCase: .lowercased,
        needsGlobe: globe,
        isSplit: true
      )
    )
    #expect(layout.device == .phoneDuo)
    #expect(layout.rows.count == 4)
    if page == .numberPad {
      #expect(layout.rows.allSatisfy { $0.items.isEmpty && !$0.isSplit })
      return
    }
    for row in layout.rows {
      #expect(row.isSplit)
    }
    let bottom = layout.rows[3].items.map(\.action)
    #expect(bottom.filter { $0 == .space }.count == 2)
    #expect(bottom.contains(.primary(.return)))
    if globe {
      #expect(bottom.contains(.nextKeyboard))
    }
    let pageKey: KeyboardAction = page == .alphabetic ? .page(.numeric) : .page(.alphabetic)
    #expect(bottom.first == pageKey)
    // Emoji gives way to the globe only off the letters.
    #expect(bottom.contains(.emoji) == (page == .alphabetic || !globe))
    if page == .alphabetic {
      let letters = layout.rows.flatMap(\.items).compactMap { item -> String? in
        if case .character(let text) = item.action {
          return text
        }
        return nil
      }
      #expect(Set(letters) == Set("abcdefghijklmnopqrstuvwxyz".map(String.init)))
    }
  }

  @Test("Full mode on iPhone Duo disables split rows")
  func fullModeFallback() {
    let layout = KeyboardLayoutSpec.build(
      KeyboardLayoutSpec.Request(
        device: .phoneDuo,
        isLandscape: true,
        page: .alphabetic,
        keyboardCase: .lowercased,
        isSplit: false
      )
    )
    #expect(layout.rows.allSatisfy { !$0.isSplit })
    // Split is the Duo's own keyboard: a request that doesn't say gets it.
    let unasked = KeyboardLayoutSpec.build(
      KeyboardLayoutSpec.Request(device: .phoneDuo, isLandscape: true, page: .alphabetic, keyboardCase: .lowercased)
    )
    for row in unasked.rows {
      #expect(row.isSplit)
    }
  }

  @Test("splitCellWidths places halves at outer edges with a center gap honoring division width")
  func splitWidths() {
    let portrait = KeyboardLayoutSpec.build(
      KeyboardLayoutSpec.Request(
        device: .phoneDuo,
        isLandscape: false,
        page: .alphabetic,
        keyboardCase: .lowercased,
        isSplit: true
      )
    )
    let portraitRow = portrait.rows[0]
    let portraitSplit = portrait.splitCellWidths(for: portraitRow, in: 657)
    #expect(portraitSplit.left.count == 5)
    #expect(portraitSplit.right.count == 5)
    // Narrower than two full halves, so the gap is the least allowed and each half's five keys share the rest.
    #expect(portraitSplit.gap == 72)
    for width in portraitSplit.left + portraitSplit.right {
      #expect(abs(width - 58.5) < 0.001)
    }
    let portraitTotal = portraitSplit.left.reduce(0, +) + portraitSplit.gap + portraitSplit.right.reduce(0, +)
    #expect(abs(portraitTotal - 657) < 0.01)

    let landscape = KeyboardLayoutSpec.build(
      KeyboardLayoutSpec.Request(
        device: .phoneDuo,
        isLandscape: true,
        page: .alphabetic,
        keyboardCase: .lowercased,
        isSplit: true,
        divisionWidth: 180
      )
    )
    let landscapeSplit = landscape.splitCellWidths(for: landscape.rows[0], in: 939)
    // Wider than two full halves: the halves stop at their cap and the gap takes the rest.
    #expect(abs(landscapeSplit.gap - 259) < 0.001)
    #expect(abs(landscapeSplit.left.reduce(0, +) - 340) < 0.001)
    #expect(landscapeSplit.left.reduce(0, +) <= landscape.metrics.maxSplitHalfWidth + 0.01)
    #expect(landscapeSplit.right.reduce(0, +) <= landscape.metrics.maxSplitHalfWidth + 0.01)
    let landscapeTotal = landscapeSplit.left.reduce(0, +) + landscapeSplit.gap + landscapeSplit.right.reduce(0, +)
    #expect(abs(landscapeTotal - 939) < 0.01)

    // Non-split row returns standard widths with zero gap.
    let phone = KeyboardLayoutSpec.build(
      KeyboardLayoutSpec.Request(device: .phone, isLandscape: false, page: .alphabetic, keyboardCase: .lowercased)
    )
    let nonSplit = phone.splitCellWidths(for: phone.rows[0], in: 390)
    #expect(nonSplit.gap == 0)
    #expect(nonSplit.right.isEmpty)
  }

  @Test("field-specific bottom keys appear in the right half on iPhone Duo")
  func fieldShortcuts() {
    for (field, expected) in [
      (UIKeyboardType.emailAddress, KeyboardAction.character("@")),
      (.URL, .urlDomain),
      (.webSearch, .character(".")),
      (.twitter, .character("#")),
    ] {
      let layout = KeyboardLayoutSpec.build(
        KeyboardLayoutSpec.Request(
          device: .phoneDuo,
          isLandscape: true,
          page: .alphabetic,
          keyboardCase: .lowercased,
          field: field,
          isSplit: true
        )
      )
      let bottom = layout.rows[3]
      let right = bottom.items.dropFirst(bottom.splitIndex ?? 0).map(\.action)
      #expect(right.contains(expected))
    }
  }

  @Test("SharedStore persists the Duo split keyboard preference")
  func splitPreference() {
    let store = SharedStore.scratch("duo-split")
    #expect(store.duoSplitKeyboard)
    store.setDuoSplitKeyboard(false)
    #expect(!store.duoSplitKeyboard)
    store.setDuoSplitKeyboard(true)
    #expect(store.duoSplitKeyboard)
  }
}
