#if os(macOS)
  import AppKit
  import Testing

  @testable import BlurtEngine

  extension SystemClipboardTests {
    /// The shell's Copy buttons go through `ClipboardCopy`, so their write is
    /// counted as Blurt's own — read-aloud's selection copy must not take it for
    /// the selected text — and stays an ordinary item a clipboard manager keeps.
    @Test("a shell copy is counted as Blurt's own write and is not marked transient")
    func shellCopyIsAnOwnWrite() {
      withClipboardRestored {
        let pb = NSPasteboard.general
        let clip = SystemClipboard()
        let before = clip.ownWriteCount

        ClipboardCopy.copy("copied")

        #expect(pb.string(forType: .string) == "copied")
        #expect(clip.ownWriteCount == before + 1)
        #expect(pb.data(forType: SystemClipboard.transientType) == nil)
        #expect(pb.data(forType: SystemClipboard.concealedType) == nil)
      }
    }
  }
#endif
