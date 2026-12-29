import BlurtiOSCore
import CoreFoundation
import CoreGraphics
import Testing
import UIKit

@Suite("Keyboard hit testing")
struct KeyboardHitTestTests {
  @Test("Resolves standard iPhone rows, centered flanks, outer margins, and side gaps")
  func phoneHitTesting() throws {
    let layout = KeyboardLayoutSpec.build(
      KeyboardLayoutSpec.Request(device: .phone, isLandscape: false, page: .alphabetic, keyboardCase: .lowercased)
    )
    let size = CGSize(width: 402, height: layout.totalHeight)
    let top = layout.metrics.edgeInsets.top
    let rowHeight = layout.metrics.rowHeight

    // Top row: q at far left (including outer margin), p at far right (including outer margin).
    let q = try #require(KeyboardHitTest.target(at: CGPoint(x: 1, y: top + 10), in: layout, size: size))
    #expect(q.item.action == .character("q"))
    #expect(q.slot == KeyboardHitTest.KeySlot(row: 0, index: 0))

    let p = try #require(KeyboardHitTest.target(at: CGPoint(x: 401, y: top + 10), in: layout, size: size))
    #expect(p.item.action == .character("p"))
    #expect(p.slot == KeyboardHitTest.KeySlot(row: 0, index: 9))

    // Row 1 (centered subset asdfghjkl): blank flanks snap to a and l, matching Apple's keyboard.
    let aFlank = try #require(
      KeyboardHitTest.target(at: CGPoint(x: 5, y: top + rowHeight + 10), in: layout, size: size))
    #expect(aFlank.item.action == .character("a"))
    let lFlank = try #require(
      KeyboardHitTest.target(at: CGPoint(x: 397, y: top + rowHeight + 10), in: layout, size: size)
    )
    #expect(lFlank.item.action == .character("l"))

    // Row 2 (usesSideGap: Shift, z..m, Delete): interior side gap resolves cleanly to Shift or z.
    let row2Y = top + rowHeight * 2 + 10
    let shift = try #require(KeyboardHitTest.target(at: CGPoint(x: 20, y: row2Y), in: layout, size: size))
    #expect(shift.item.action == .shift)
    let gapHit = try #require(
      KeyboardHitTest.target(at: CGPoint(x: shift.frame.maxX + 2, y: row2Y), in: layout, size: size)
    )
    #expect(gapHit.item.action == .shift || gapHit.item.action == .character("z"))
    let delete = try #require(KeyboardHitTest.target(at: CGPoint(x: 385, y: row2Y), in: layout, size: size))
    #expect(delete.item.action == .backspace)

    // Row 3: 123, Emoji, Space, Return.
    let row3Y = top + rowHeight * 3 + 10
    let space = try #require(KeyboardHitTest.target(at: CGPoint(x: 201, y: row3Y), in: layout, size: size))
    #expect(space.item.action == .space)
    let primary = try #require(KeyboardHitTest.target(at: CGPoint(x: 380, y: row3Y), in: layout, size: size))
    #expect(primary.item.action == .primary(.return))

    // Touch slightly above row 0 within top edge inset still snaps to row 0.
    let topEdge = try #require(KeyboardHitTest.target(at: CGPoint(x: 20, y: 0), in: layout, size: size))
    #expect(topEdge.slot.row == 0)

    // Touch far outside bounds returns nil.
    #expect(KeyboardHitTest.target(at: CGPoint(x: -50, y: 10), in: layout, size: size, edgeMargin: 24) == nil)
    #expect(KeyboardHitTest.target(at: CGPoint(x: 100, y: -30), in: layout, size: size, edgeMargin: 24) == nil)
  }

  @Test("Biases outer bezels and gaps around Return away from accidental newlines")
  func returnBezelAndGapGuards() throws {
    let layout = KeyboardLayoutSpec.build(
      KeyboardLayoutSpec.Request(device: .phone, isLandscape: false, page: .alphabetic, keyboardCase: .lowercased)
    )
    let size = CGSize(width: 402, height: layout.totalHeight)
    let row3Y = layout.metrics.edgeInsets.top + layout.metrics.rowHeight * 3
    let primary = try #require(KeyboardHitTest.target(at: CGPoint(x: 350, y: row3Y + 25), in: layout, size: size))
    #expect(primary.item.action == .primary(.return))

    // Outer right bezel past Return's visible cap and bottom bezel below it are ignored.
    #expect(KeyboardHitTest.target(at: CGPoint(x: 401, y: row3Y + 25), in: layout, size: size) == nil)
    #expect(KeyboardHitTest.target(at: CGPoint(x: 350, y: size.height - 1), in: layout, size: size) == nil)

    // Upper gap above Return's visible cap resolves to Row 2 (m or Delete), not Return.
    let aboveReturn = try #require(KeyboardHitTest.target(at: CGPoint(x: 360, y: row3Y + 1), in: layout, size: size))
    #expect(aboveReturn.item.action == .backspace)
    let aboveLeftReturn = try #require(
      KeyboardHitTest.target(at: CGPoint(x: 315, y: row3Y + 1), in: layout, size: size)
    )
    #expect(aboveLeftReturn.item.action == .character("m"))

    // Left gap and Space-adjacent guard band resolve to Space instead of Return.
    let nearSpace = try #require(
      KeyboardHitTest.target(at: CGPoint(x: primary.frame.minX + 5, y: row3Y + 25), in: layout, size: size)
    )
    #expect(nearSpace.item.action == .space)
  }

  @Test("Biases URL and Duo split Return gaps toward adjacent keys")
  func urlAndDuoReturnGapGuards() throws {
    // URL keyboard where Return follows `.com` (non-space): left half-gap resolves to `.com`.
    let urlLayout = KeyboardLayoutSpec.build(
      KeyboardLayoutSpec.Request(
        device: .phone, isLandscape: false, page: .alphabetic, keyboardCase: .lowercased, field: .URL
      )
    )
    let urlSize = CGSize(width: 402, height: urlLayout.totalHeight)
    let urlRow3Y = urlLayout.metrics.edgeInsets.top + urlLayout.metrics.rowHeight * 3
    let urlReturn = try #require(
      KeyboardHitTest.target(at: CGPoint(x: 350, y: urlRow3Y + 25), in: urlLayout, size: urlSize)
    )
    #expect(urlReturn.item.action == .primary(.return))
    let urlGap = try #require(
      KeyboardHitTest.target(at: CGPoint(x: urlReturn.frame.minX + 1, y: urlRow3Y + 25), in: urlLayout, size: urlSize)
    )
    #expect(urlGap.item.action == .urlDomain)

    // Duo split keyboard: upper gap above Return resolves to Row 2 right half (Delete), and
    // left Space-adjacent guard band resolves to right Space.
    let duoLayout = KeyboardLayoutSpec.build(
      KeyboardLayoutSpec.Request(
        device: .phoneDuo, isLandscape: false, page: .alphabetic, keyboardCase: .lowercased, isSplit: true
      )
    )
    let duoSize = CGSize(width: 669, height: duoLayout.totalHeight)
    let duoRow3Y = duoLayout.metrics.edgeInsets.top + duoLayout.metrics.rowHeight * 3
    let duoReturn = try #require(
      KeyboardHitTest.target(at: CGPoint(x: 620, y: duoRow3Y + 25), in: duoLayout, size: duoSize)
    )
    #expect(duoReturn.item.action == .primary(.return))
    let duoAbove = try #require(
      KeyboardHitTest.target(at: CGPoint(x: 620, y: duoRow3Y + 1), in: duoLayout, size: duoSize)
    )
    #expect(duoAbove.item.action == .backspace)
    let duoSpace = try #require(
      KeyboardHitTest.target(at: CGPoint(x: duoReturn.frame.minX + 5, y: duoRow3Y + 25), in: duoLayout, size: duoSize)
    )
    #expect(duoSpace.item.action == .space)
  }

  @Test("Duo split rows resolve both halves and leave the center hinge gap dead")
  func duoSplitHitTesting() throws {
    let layout = KeyboardLayoutSpec.build(
      KeyboardLayoutSpec.Request(
        device: .phoneDuo,
        isLandscape: false,
        page: .alphabetic,
        keyboardCase: .lowercased,
        isSplit: true
      )
    )
    let size = CGSize(width: 669, height: layout.totalHeight)
    let row0Y = layout.metrics.edgeInsets.top + 10

    let q = try #require(KeyboardHitTest.target(at: CGPoint(x: 20, y: row0Y), in: layout, size: size))
    #expect(q.item.action == .character("q"))
    #expect(q.slot == KeyboardHitTest.KeySlot(row: 0, index: 0))

    let p = try #require(KeyboardHitTest.target(at: CGPoint(x: 650, y: row0Y), in: layout, size: size))
    #expect(p.item.action == .character("p"))
    #expect(p.slot == KeyboardHitTest.KeySlot(row: 0, index: 9))

    // Center hinge gap returns nil.
    #expect(KeyboardHitTest.target(at: CGPoint(x: 334.5, y: row0Y), in: layout, size: size) == nil)
  }

  @Test("Empty or zero-sized layouts return nil safely")
  func emptyAndZeroSize() {
    let layout = KeyboardLayoutSpec.build(
      KeyboardLayoutSpec.Request(device: .phone, isLandscape: false, page: .alphabetic, keyboardCase: .lowercased)
    )
    #expect(KeyboardHitTest.target(at: CGPoint(x: 10, y: 10), in: layout, size: .zero) == nil)
    let emptyPad = KeyboardLayoutSpec.build(
      KeyboardLayoutSpec.Request(device: .phone, isLandscape: false, page: .numberPad, keyboardCase: .lowercased)
    )
    #expect(
      KeyboardHitTest.target(at: CGPoint(x: 10, y: 10), in: emptyPad, size: CGSize(width: 402, height: 216)) == nil)
  }
}
