#if os(macOS)
  import ApplicationServices
  import CoreGraphics

  /// The engine's one Accessibility read layer: the checked casts every
  /// attribute value goes through, the one `AXUIElementCopyAttributeValue`
  /// primitive (`value`), and the typed reads over it — each nil (or empty)
  /// when the element doesn't answer. The focus capture (`FocusCapture`), the
  /// Control Your Mac key's steps (`SystemVoiceCommandPerformer`) and the
  /// permission nudge (`PermissionsChecker`) all read through here.
  ///
  /// Two timeout regimes, kept apart on purpose: the focus capture bounds its
  /// reads process-wide (`FocusCapture.systemFocusedElement` sets 1 s on the
  /// system-wide element), so it reads with `uncappedElement`, leaving each
  /// element on that bound. The steps cap every element they hand on at
  /// `ScreenSnapshot.callTimeout` (`capped`, `element`).
  enum AXRead {
    /// Outcome of a batched `AXUIElementCopyMultipleAttributeValues` read.
    /// Keeps "the target refused the batched call" (`succeeded == false`) apart
    /// from "the call succeeded and none of the attributes were present" without
    /// returning an optional dictionary.
    struct Batch {
      let succeeded: Bool
      let values: [String: CFTypeRef]

      func string(_ attribute: String, fallback element: AXUIElement) -> String? {
        succeeded ? (values[attribute] as? String)?.trimmedNonEmpty() : AXRead.string(element, attribute)
      }

      func uncappedElement(_ attribute: String, fallback element: AXUIElement) -> AXUIElement? {
        succeeded ? values[attribute].flatMap(AXRead.asElement) : AXRead.uncappedElement(element, attribute)
      }

      func range(_ attribute: String, fallback element: AXUIElement) -> CFRange? {
        succeeded ? values[attribute].flatMap(AXRead.asRange) : AXRead.value(element, attribute).flatMap(AXRead.asRange)
      }

      subscript(_ attribute: String) -> CFTypeRef? { values[attribute] }
    }

    // MARK: - Checked CF downcasts
    //
    // AX attribute values arrive as CFTypeRef from *other apps'* accessibility
    // implementations, so a misbehaving app returning the wrong CF type must read
    // as "nothing readable" (nil), never flow onward mistyped. CF bridging makes
    // `as?` a compile-time "always succeeds" warning (an error under
    // -warnings-as-errors), so the runtime check is CFGetTypeID; after it the
    // force-cast below each guard is provably safe — these two helpers are the
    // only force_cast sites in the repo. Pure type checks, so the unit tests
    // exercise both arms without Accessibility trust.

    /// `ref` as an `AXUIElement`, or `nil` when it's some other CF type.
    static func asElement(_ ref: CFTypeRef) -> AXUIElement? {
      guard CFGetTypeID(ref) == AXUIElementGetTypeID() else {
        return nil
      }
      // swiftlint:disable:next force_cast - guarded by CFGetTypeID == AXUIElementGetTypeID() above.
      return (ref as! AXUIElement)
    }

    /// `ref` decoded as an `AXValue`-wrapped `CFRange` (the selected-text-range
    /// payload), or `nil` when it's some other CF type or a non-range `AXValue`
    /// (`AXValueGetValue` checks the payload type and refuses a mismatch).
    static func asRange(_ ref: CFTypeRef) -> CFRange? {
      decode(ref, .cfRange, CFRange())
    }

    /// `ref` decoded as an `AXValue` of `type` — a range, a point, a size —
    /// or `nil` when it's some other CF type or holds another kind of value.
    /// `empty` is the storage `AXValueGetValue` writes into — plain bytes
    /// (`BitwiseCopyable`), as every `AXValueType` payload is.
    static func decode<T: BitwiseCopyable>(_ ref: CFTypeRef, _ type: AXValueType, _ empty: T) -> T? {
      guard CFGetTypeID(ref) == AXValueGetTypeID() else {
        return nil
      }
      // swiftlint:disable:next force_cast - guarded by CFGetTypeID == AXValueGetTypeID() above.
      let value = ref as! AXValue
      var decoded = empty
      guard unsafe AXValueGetValue(value, type, &decoded) else {
        return nil
      }
      return decoded
    }

    // MARK: - Reads

    /// Reads `attributes` in one cross-process round trip
    /// (`AXUIElementCopyMultipleAttributeValues`). Attributes the element does
    /// not support come back as `AXError`-wrapped `AXValue`s and are omitted.
    static func multiple(_ element: AXUIElement, _ attributes: [String]) -> Batch {
      var values: CFArray?
      guard
        unsafe AXUIElementCopyMultipleAttributeValues(
          element, attributes as CFArray, AXCopyMultipleAttributeOptions(rawValue: 0), &values
        ) == .success,
        let array = values as? [CFTypeRef]
      else {
        return Batch(succeeded: false, values: [:])
      }
      var read: [String: CFTypeRef] = [:]
      read.reserveCapacity(attributes.count)
      for (name, value) in zip(attributes, array) where decode(value, .axError, AXError.success) == nil {
        read[name] = value
      }
      return Batch(succeeded: true, values: read)
    }

    /// The attribute's value as the element answered it, or nil when the read
    /// fails. Every typed read below goes through this one call.
    static func value(_ element: AXUIElement, _ attribute: String) -> CFTypeRef? {
      var value: CFTypeRef?
      guard unsafe AXUIElementCopyAttributeValue(element, attribute as CFString, &value) == .success else {
        return nil
      }
      return value
    }

    /// Reads a `String`-valued AX attribute, returning `nil` for missing,
    /// non-string, or blank values. Trims, which is what the *label-ish*
    /// attributes want (role, title, placeholder, description). Do **not** use it
    /// for `kAXValueAttribute` when a caret offset will index the result — see
    /// `rawString`.
    static func string(_ element: AXUIElement, _ attribute: String) -> String? {
      rawString(element, attribute)?.trimmedNonEmpty()
    }

    /// Reads a `String`-valued AX attribute **verbatim** — no trimming, so a
    /// caret offset taken from the same element still indexes it correctly.
    ///
    /// `kAXSelectedTextRange` locations are UTF-16 offsets into the element's
    /// *original* value. Trimming shifts every offset past a leading whitespace run
    /// and shortens the string, so slicing a trimmed value with an untrimmed caret
    /// silently returns the wrong text (or falls back to the whole tail, which
    /// destroys the trailing-whitespace signal `withLeadingSeparator` reads).
    static func rawString(_ element: AXUIElement, _ attribute: String) -> String? {
      value(element, attribute) as? String
    }

    // An attribute the element doesn't carry is nil, apart from one set to false.
    // swiftlint:disable:next discouraged_optional_boolean
    static func bool(_ element: AXUIElement, _ attribute: String) -> Bool? {
      value(element, attribute) as? Bool
    }

    /// Reads an `AXUIElement`-valued attribute (the containing window, the
    /// parent), left on whatever messaging timeout is in force: the focus
    /// capture's process-wide one (`FocusCapture.systemFocusedElement`).
    static func uncappedElement(_ element: AXUIElement, _ attribute: String) -> AXUIElement? {
      value(element, attribute).flatMap(asElement)
    }

    /// Reads an `AXUIElement`-valued attribute, its calls capped (`capped`).
    static func element(_ element: AXUIElement, _ attribute: String) -> AXUIElement? {
      uncappedElement(element, attribute).map(capped)
    }

    /// `pid`'s application element, its calls capped.
    static func app(_ pid: pid_t) -> AXUIElement {
      capped(AXUIElementCreateApplication(pid))
    }

    /// The focused window, else the main one, else the first the app lists:
    /// Calculator answered neither of the first two (2026-11-04).
    static func window(of app: AXUIElement) -> AXUIElement? {
      element(app, kAXFocusedWindowAttribute) ?? element(app, kAXMainWindowAttribute)
        ?? (value(app, kAXWindowsAttribute) as? [AXUIElement])?.first.map(capped)
    }

    /// `element` with its calls capped at `ScreenSnapshot.callTimeout`. The
    /// cap belongs to each element reference, not the app, and the default
    /// is six seconds: Music took 18 s over one read with three slow answers
    /// (2026-11-03). Every element these reads hand on is capped.
    static func capped(_ element: AXUIElement) -> AXUIElement {
      AXUIElementSetMessagingTimeout(element, ScreenSnapshot.callTimeout)
      return element
    }

    /// Its frame in global, top-left-origin coordinates — the ones a
    /// `CGEvent` click takes — in one round trip for the two attributes.
    static func frame(_ element: AXUIElement) -> CGRect? {
      Node(element, batch: [kAXPositionAttribute, kAXSizeAttribute]).frame
    }

    static func isSettable(_ element: AXUIElement, _ attribute: String) -> Bool {
      var settable: DarwinBoolean = false
      return unsafe AXUIElementIsAttributeSettable(element, attribute as CFString, &settable) == .success
        && settable.boolValue
    }

    static func isPressable(_ element: AXUIElement) -> Bool {
      var names: CFArray?
      guard unsafe AXUIElementCopyActionNames(element, &names) == .success else {
        return false
      }
      return (names as? [String])?.contains(kAXPressAction) ?? false
    }
  }
#endif
