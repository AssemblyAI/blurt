import BlurtDesign
import BlurtiOSCore
import Testing
import UIKit

/// Dictation lives entirely above the keys.
@Suite("Typing keyboard")
struct BlurtLayoutTests {
  @Test("Accent menus fit the keyboard and track the finger in either direction", arguments: [320, 390, 402, 768])
  func accentMenus(width: CGFloat) throws {
    for (key, position, direction, accent) in [("a", 0.1, 1, "à"), ("e", 0.25, 1, "è"), ("o", 0.85, -1, "ò")] {
      let choices = KeyboardDiacritics.alternatives(for: .character(key), uppercased: false)
      let center = width * position - 4
      let menu = try #require(KeyboardDiacritics.Menu(choices: choices, center: center, availableWidth: width - 8))
      let half = menu.pitch * CGFloat(choices.count) / 2
      #expect(center + menu.offset - half >= -0.01)
      #expect(center + menu.offset + half <= width - 8 + 0.01)
      #expect(menu.choices[menu.selection(at: 0)] == key)
      #expect(menu.choices[menu.selection(at: menu.pitch * CGFloat(direction))] == accent)
      #expect(menu.selection(at: -width) == 0)
      #expect(menu.selection(at: width) == choices.count - 1)
      #expect(Set(menu.choices) == Set(choices))
    }
  }

  @Test(
    "all pages build expected key rows with and without an in-row globe",
    arguments: [KeyboardPage.alphabetic, .numeric, .symbolic, .numberPad], [false, true])
  func standardKeys(page: KeyboardPage, globe: Bool) {
    let layout = KeyboardLayoutSpec.build(
      KeyboardLayoutSpec.Request(
        device: .phone, isLandscape: false, page: page, keyboardCase: .lowercased, needsGlobe: globe
      )
    )
    let metrics = KeyboardLayoutSpec.phonePortraitMetrics()
    #expect(layout.metrics == metrics)
    #expect(layout.rows.count == 4)
    for row in layout.rows {
      #expect(row.height == metrics.rowHeight)
    }
    if page == .alphabetic {
      #expect(layout.rows[0].items.map(\.action) == "qwertyuiop".map { KeyboardAction.character(String($0)) })
      #expect(layout.rows[1].isCenteredSubset)
      #expect(layout.rows[2].usesSideGap)
      let bottom = layout.rows[3].items
      if !globe {
        #expect(bottom.count == 4)
        #expect(bottom[0].action == .page(.numeric))
        #expect(bottom[1].action == .emoji)
        #expect(bottom[0].width == .percentage(0.125))
        #expect(bottom[1].width == .percentage(0.125))
        #expect(bottom[2].action == .space)
        #expect(bottom[3].action == .primary(.return))
      } else {
        #expect(bottom.map(\.action).contains(.nextKeyboard))
        #expect(bottom.map(\.action).contains(.emoji))
      }
    } else if page == .numeric || page == .symbolic {
      let bottom = layout.rows[3].items
      if !globe {
        #expect(bottom.map(\.action) == [.page(.alphabetic), .emoji, .space, .primary(.return)])
        #expect(bottom[0].width == .percentage(0.125))
        #expect(bottom[1].width == .percentage(0.125))
      }
    }
    #expect(!layout.rows.flatMap(\.items).contains { $0.action == .mic })
  }

  @Test("Rotation keeps the phone's keys and gives the host back its space in landscape")
  func rotation() throws {
    let landscape = KeyboardLayoutSpec.build(
      KeyboardLayoutSpec.Request(device: .phone, isLandscape: true, page: .alphabetic, keyboardCase: .lowercased)
    )
    let bottom = try #require(landscape.rows.last?.items)
    #expect(bottom[1].action == .emoji)
    #expect(bottom[1].width == .percentage(0.125))

    let portrait = KeyboardLayoutSpec.build(
      KeyboardLayoutSpec.Request(device: .phone, isLandscape: false, page: .alphabetic, keyboardCase: .lowercased)
    )
    #expect(portrait.totalHeight > landscape.totalHeight)
  }

  @Test("Ordinary typing starts on letters, with 123 and ABC one tap away")
  func lettersFirst() throws {
    for page in [UIKeyboardType.default, .emailAddress, .webSearch, .URL, .twitter] {
      #expect(KeyboardLayoutSpec.openingPage(for: page) == .alphabetic)
    }
    let letters = KeyboardLayoutSpec.build(
      KeyboardLayoutSpec.Request(device: .phone, isLandscape: false, page: .alphabetic, keyboardCase: .lowercased)
    )
    #expect(letters.rows.last?.items.first?.action == .page(.numeric))
    #expect(KeyboardLayoutSpec.openingPage(for: .numbersAndPunctuation) == .numeric)
    for type in [UIKeyboardType.numberPad, .asciiCapableNumberPad, .decimalPad] {
      #expect(KeyboardLayoutSpec.openingPage(for: type) == .numberPad)
    }
    let layout = KeyboardLayoutSpec.build(
      KeyboardLayoutSpec.Request(device: .phone, isLandscape: false, page: .numeric, keyboardCase: .lowercased)
    )
    let first = try #require(layout.rows.first)
    #expect(first.items.map(\.action) == "1234567890".map { KeyboardAction.character(String($0)) })
    #expect(layout.rows.last?.items.first?.action == .page(.alphabetic))
    let numbers = KeyboardLayoutSpec.build(
      KeyboardLayoutSpec.Request(
        device: .phone,
        isLandscape: false,
        page: .numeric,
        keyboardCase: .lowercased,
        field: .numbersAndPunctuation
      )
    )
    let bottom = try #require(numbers.rows.last?.items)
    #expect(bottom.map(\.action) == [.page(.alphabetic), .space, .primary(.return)])
    #expect(bottom.first?.width == .percentage(0.25))
  }

  @Test("One keyboard follows different fields and their Return keys")
  func fieldActions() throws {
    for (type, key) in [
      (UIKeyboardType.emailAddress, UIReturnKeyType.next), (.URL, .go), (.webSearch, .search),
      (.twitter, .send), (.default, .send), (.default, .default),
    ] {
      let returnKey = KeyboardReturnKey(uiReturnKeyType: key)
      let layout = KeyboardLayoutSpec.build(
        KeyboardLayoutSpec.Request(
          device: .phone,
          isLandscape: false,
          page: .alphabetic,
          keyboardCase: .lowercased,
          field: type,
          returnKey: returnKey
        )
      )
      let row = try #require(layout.rows.last?.items)
      let actions = row.map(\.action)
      if type == .twitter {
        #expect(actions.suffix(2) == [.character("@"), .character("#")])
      } else {
        #expect(actions.last == .primary(returnKey))
      }
      if type == .emailAddress {
        #expect(actions.contains(.character("@")))
        #expect(actions.contains(.character(".")))
      }
      if type == .URL {
        #expect(actions[2...4] == [.character("."), .character("/"), .urlDomain])
        #expect(row[2...4].allSatisfy { $0.width == .available })
      }
      if type == .webSearch {
        #expect(row.first { $0.action == .character(".") }?.width == .percentage(0.1))
        #expect(row.last?.width == .percentage(0.175))
      }
    }
  }

  @Test("the bar and the margins make Apple's band above the keys and Apple's keyboard height")
  func bands() throws {
    let glass = try AppleGeometry.load("apple-geometry-glass-402")
    let band = DesignTokens.Metrics.voicebarHeight + DesignTokens.Metrics.marginVertical
    #expect(abs(band - CGFloat(glass.cap["topBand"] ?? 0)) < 0.001)
    let rows = 4 * DesignTokens.Metrics.keyHeight + 3 * DesignTokens.Metrics.rowGap
    let metrics = KeyboardLayoutSpec.phonePortraitMetrics()
    let halfGap = metrics.keyGap / 2
    let halfRowGap = metrics.rowGap / 2
    #expect(metrics.edgeInsets.leading + halfGap == DesignTokens.Metrics.marginSide)
    #expect(metrics.edgeInsets.trailing + halfGap == DesignTokens.Metrics.marginSide)
    #expect(metrics.edgeInsets.top + halfRowGap == DesignTokens.Metrics.marginVertical)
    let bottom = metrics.edgeInsets.bottom + halfRowGap + DesignTokens.Metrics.marginHost
    #expect(bottom == DesignTokens.Metrics.marginBottomKeys)
    let height = band + rows + bottom
    #expect(abs(height - CGFloat(glass.cap["keyboardHeight"] ?? 0)) < 0.001)
  }

  @Test("Phone cell widths match Apple's 402 pt glass geometry within 0.5 pt")
  func phoneGlassCellWidths() throws {
    let glass = try AppleGeometry.load("apple-geometry-glass-402")
    let layout = KeyboardLayoutSpec.build(
      KeyboardLayoutSpec.Request(device: .phone, isLandscape: false, page: .alphabetic, keyboardCase: .lowercased)
    )
    let available = glass.width - layout.metrics.edgeInsets.leading - layout.metrics.edgeInsets.trailing
    let r1 = layout.cellWidths(for: layout.rows[0], in: available)
    #expect(abs((r1[0] - layout.metrics.keyGap) - CGFloat(glass.cap["letter"] ?? 0)) <= 0.5)

    let r3 = layout.cellWidths(for: layout.rows[2], in: available)
    #expect(abs((r3[0] - layout.metrics.keyGap) - CGFloat(glass.cap["side"] ?? 0)) <= 0.5)

    let r4 = layout.cellWidths(for: layout.rows[3], in: available)
    #expect(abs((r4[0] - layout.metrics.keyGap) - CGFloat(glass.cap["abc"] ?? 0)) <= 0.5)
    #expect(abs((r4[2] - layout.metrics.keyGap) - CGFloat(glass.cap["space"] ?? 0)) <= 0.5)
    #expect(abs((r4[3] - layout.metrics.keyGap) - CGFloat(glass.cap["return"] ?? 0)) <= 0.5)
  }

  @Test("Automatic Return uses the whole field, including text after the cursor")
  func automaticReturn() {
    let rig = KeyboardRig(store: .scratch())
    let field = rig.proxy
    field.enablesReturnKeyAutomatically = true
    rig.model.contextChanged()
    #expect(!rig.model.isReturnKeyEnabled)
    field.after = "hi"
    rig.model.contextChanged()
    #expect(rig.model.isReturnKeyEnabled)
    field.after = ""
    #expect(!rig.model.refreshReturnKey(in: field))
    field.insertText(" ")
    rig.model.hostEdited()
    #expect(rig.model.isReturnKeyEnabled)
    field.deleteBackward()
    rig.model.hostEdited()
    #expect(!rig.model.isReturnKeyEnabled)
    field.enablesReturnKeyAutomatically = false
    rig.model.contextChanged()
    #expect(rig.model.isReturnKeyEnabled)
  }

  @Test("Auto-capitalization, double-space period, diacritics, and return key metadata")
  func autoCaseAndDiacritics() {
    let proxy = FakeProxy()
    proxy.autocapitalizationType = .sentences
    proxy.before = ""
    #expect(KeyboardAutoCase.preferredCase(for: proxy) == .uppercased)
    proxy.before = "Hi"
    #expect(KeyboardAutoCase.preferredCase(for: proxy) == .lowercased)
    proxy.before = "Hi. "
    #expect(KeyboardAutoCase.preferredCase(for: proxy) == .uppercased)
    proxy.before = "Hi\n"
    #expect(KeyboardAutoCase.preferredCase(for: proxy) == .uppercased)
    proxy.before = "“"
    #expect(KeyboardAutoCase.preferredCase(for: proxy) == .uppercased)
    proxy.before = "("
    #expect(KeyboardAutoCase.preferredCase(for: proxy) == .uppercased)
    proxy.before = "Hi.” "
    #expect(KeyboardAutoCase.preferredCase(for: proxy) == .uppercased)
    proxy.before = "Hi!) "
    #expect(KeyboardAutoCase.preferredCase(for: proxy) == .lowercased)
    proxy.before = "She said “"
    #expect(KeyboardAutoCase.preferredCase(for: proxy) == .lowercased)
    proxy.before = "Wait… "
    #expect(KeyboardAutoCase.preferredCase(for: proxy) == .lowercased)

    proxy.autocapitalizationType = .words
    proxy.before = "hello "
    #expect(KeyboardAutoCase.preferredCase(for: proxy) == .uppercased)
    proxy.before = "hello"
    #expect(KeyboardAutoCase.preferredCase(for: proxy) == .lowercased)

    proxy.autocapitalizationType = .allCharacters
    #expect(KeyboardAutoCase.preferredCase(for: proxy) == .capsLocked)

    proxy.autocapitalizationType = .none
    #expect(KeyboardAutoCase.preferredCase(for: proxy) == .lowercased)

    #expect(KeyboardAutoCase.shouldInsertPeriodOnDoubleSpace(before: "hello "))
    #expect(!KeyboardAutoCase.shouldInsertPeriodOnDoubleSpace(before: "hello. "))
    #expect(!KeyboardAutoCase.shouldInsertPeriodOnDoubleSpace(before: " "))

    #expect(KeyboardDiacritics.alternatives(for: .character("e"), uppercased: false).contains("é"))
    #expect(KeyboardDiacritics.alternatives(for: .character("s"), uppercased: true).contains("SS"))
    #expect(KeyboardDiacritics.alternatives(for: .urlDomain, uppercased: false).contains(".org"))
    #expect(KeyboardDiacritics.alternatives(for: .space, uppercased: false).isEmpty)

    for raw: UIReturnKeyType in [
      .default, .go, .google, .join, .next, .route, .search, .send, .yahoo, .done, .emergencyCall, .continue,
    ] {
      let key = KeyboardReturnKey(uiReturnKeyType: raw)
      #expect(!key.title.isEmpty)
      #expect(!key.accessibilityLabel.isEmpty)
    }
    #expect(KeyboardReturnKey.search.isAccented)
    #expect(!KeyboardReturnKey.return.isAccented)
    #expect(KeyboardReturnKey.return.glassSymbol == "return")
  }
}

extension BlurtLayoutTests {
  @Test("An in-row globe preserves URL and email bottom-row shortcuts")
  func globePreservesFieldShortcuts() {
    let url = KeyboardLayoutSpec.build(
      KeyboardLayoutSpec.Request(
        device: .phone, isLandscape: false, page: .alphabetic, keyboardCase: .lowercased, field: .URL, needsGlobe: true
      )
    )
    let urlActions = url.rows.last?.items.map(\.action) ?? []
    #expect(urlActions.contains(.nextKeyboard))
    #expect(urlActions.contains(.urlDomain))
    #expect(urlActions.contains(.character("/")))

    let email = KeyboardLayoutSpec.build(
      KeyboardLayoutSpec.Request(
        device: .phone,
        isLandscape: false,
        page: .alphabetic,
        keyboardCase: .lowercased,
        field: .emailAddress,
        needsGlobe: true
      )
    )
    let emailActions = email.rows.last?.items.map(\.action) ?? []
    #expect(emailActions.contains(.nextKeyboard))
    #expect(emailActions.contains(.character("@")))
    #expect(emailActions.contains(.character(".")))
  }
}
