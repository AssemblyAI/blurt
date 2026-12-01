#if os(macOS)
  import ApplicationServices
  import Testing

  @testable import BlurtEngine

  /// The checked CFTypeRef downcasts behind the Accessibility reads
  /// (`AXRead.asElement` / `.asRange`). Attribute values arrive from
  /// *other apps'* AX implementations, so a wrong CF type must decode to `nil`,
  /// never flow onward mistyped. Pure type checks — no Accessibility trust, no
  /// focused element, and no cross-process IPC needed.
  @Suite("AXRead checked downcasts")
  struct AXDowncastTests {
    @Test("asElement passes a real AXUIElement through")
    func elementAccepted() {
      // The system-wide element is just a local ref — creating it needs no trust.
      #expect(AXRead.asElement(AXUIElementCreateSystemWide()) != nil)
    }

    @Test("asElement rejects a non-element CF value")
    func elementWrongTypeRejected() {
      #expect(AXRead.asElement("not an element" as CFString) == nil)
    }

    @Test("asRange decodes an AXValue-wrapped CFRange")
    func rangeDecoded() throws {
      var range = CFRange(location: 4, length: 2)
      let wrapped = try unsafe #require(AXValueCreate(.cfRange, &range))
      let decoded = try #require(AXRead.asRange(wrapped))
      #expect(decoded.location == 4)
      #expect(decoded.length == 2)
    }

    @Test("asRange rejects a non-AXValue CF value")
    func rangeWrongTypeRejected() {
      #expect(AXRead.asRange("not a range" as CFString) == nil)
    }

    @Test("asRange rejects an AXValue holding a non-range payload")
    func rangeWrongPayloadRejected() throws {
      var point = CGPoint(x: 1, y: 2)
      let wrapped = try unsafe #require(AXValueCreate(.cgPoint, &point))
      #expect(AXRead.asRange(wrapped) == nil)
    }
  }
#endif
