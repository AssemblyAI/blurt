#if os(macOS)
  import Carbon.HIToolbox
  import Foundation

  /// The characters the user's keyboard layout types, by virtual key code
  /// (the approach of AXorcist's `Element+Keyboard.swift`, MIT). What every
  /// synthesized shortcut is resolved against — the paste's ⌘V, the read-aloud
  /// copy's ⌘C, a voice command's chord — because macOS matches a ⌘ shortcut by
  /// the character its key types, not by the key's US position: on Dvorak the
  /// US "V" key types "k", so a hardcoded `kVK_ANSI_V` is ⌘K there.
  enum KeyboardLayout {
    /// Each lowercase character the current ASCII-capable layout types, and the
    /// first key code that types it — the main row's digits before the
    /// keypad's. With `commandHeld` the layout is read as it types under ⌘,
    /// which differs for layouts like "Dvorak – QWERTY ⌘" (QWERTY while ⌘ is
    /// down). Empty when the layout can't be read. Main-actor: Text Input
    /// Sources must be asked from the main thread.
    @MainActor
    static func current(commandHeld: Bool = false) -> [Character: UInt16] {
      var map: [Character: UInt16] = [:]
      readLayout(commandHeld: commandHeld) { code, character in
        if map[character] == nil { map[character] = code }
        return false
      }
      return map
    }

    /// The first key code that types `character` on the current layout — what
    /// `current(commandHeld:)[character]` answers, without translating the
    /// keys after it. Nil when the layout can't be read or has no such key.
    @MainActor
    static func keyCode(typing character: Character, commandHeld: Bool) -> UInt16? {
      var found: UInt16?
      readLayout(commandHeld: commandHeld) { code, typed in
        guard typed == character else {
          return false
        }
        found = code
        return true
      }
      return found
    }

    /// The key that types `character` with ⌘ held on the user's layout, or
    /// `ansiFallback` (its US position) when the layout can't be read or has no
    /// key for it. Hops to the main actor for the layout read, which stops at
    /// the first key that types it.
    static func commandKeyCode(for character: Character, ansiFallback: UInt16) async -> UInt16 {
      await MainActor.run { keyCode(typing: character, commandHeld: true) } ?? ansiFallback
    }

    /// Translates each virtual key code in order, 0 to 127, handing `visit`
    /// each one that types a single character, until `visit` answers true.
    /// Visits nothing when the layout can't be read.
    @MainActor
    private static func readLayout(commandHeld: Bool, _ visit: (UInt16, Character) -> Bool) {
      guard let source = unsafe TISCopyCurrentASCIICapableKeyboardLayoutInputSource()?.takeRetainedValue(),
        let raw = unsafe TISGetInputSourceProperty(source, kTISPropertyUnicodeKeyLayoutData)
      else {
        return
      }
      // `UCKeyTranslate` takes the Carbon modifier mask shifted down a byte.
      let modifiers = commandHeld ? UInt32((cmdKey >> 8) & 0xFF) : 0
      let data = unsafe Unmanaged<CFData>.fromOpaque(raw).takeUnretainedValue() as Data
      unsafe data.withUnsafeBytes { buffer in
        guard let layout = unsafe buffer.baseAddress?.assumingMemoryBound(to: UCKeyboardLayout.self) else {
          return
        }
        // Reused across all 128 keycodes so the loop makes no per-key heap allocations.
        var characters = [UniChar](repeating: 0, count: 4)
        for code in UInt16(0)..<128 {
          guard
            let character = unsafe character(
              typedBy: code, modifiers: modifiers, on: layout, buffer: &characters
            )
          else { continue }
          guard !visit(code, character) else {
            return
          }
        }
      }
    }

    private static func character(
      typedBy code: UInt16,
      modifiers: UInt32,
      on layout: UnsafePointer<UCKeyboardLayout>,
      buffer characters: inout [UniChar]
    ) -> Character? {
      var deadKeys: UInt32 = 0
      var length = 0
      let status = unsafe UCKeyTranslate(
        layout,
        code,
        UInt16(kUCKeyActionDown),
        modifiers,
        UInt32(LMGetKbdType()),
        OptionBits(kUCKeyTranslateNoDeadKeysBit),
        &deadKeys,
        characters.count,
        &length,
        &characters
      )
      guard status == noErr, length == 1 else {
        return nil
      }
      let unit = characters[0]
      // Fast ASCII lowercase without allocating a temporary `String`.
      if unit >= 0x41, unit <= 0x5A, let scalar = Unicode.Scalar(unit + 0x20) {
        return Character(scalar)
      }
      guard let scalar = Unicode.Scalar(unit) else {
        return nil
      }
      if unit < 0x80 {
        return Character(scalar)
      }
      return Character(String(scalar).lowercased())
    }
  }
#endif
