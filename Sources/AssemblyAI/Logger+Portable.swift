#if !canImport(os)
  /// A stand-in for `os.Logger` where there is no `os` module (Linux), so the SDK
  /// type-checks in a Linux sandbox before CI builds it on macOS (#569). It drops every
  /// message. It accepts the interpolations the SDK's log lines use (`privacy:` and
  /// `format: .fixed(precision:)`) for a value of any type, so code that compiles against
  /// `os` compiles here too. The reverse is not guaranteed: this accepts some
  /// interpolations `os` refuses, and the macOS build is still the authority.
  public struct Logger: Sendable {
    /// The message a log call takes: built from a string literal, then discarded.
    public struct Message: ExpressibleByStringInterpolation, Sendable {
      public struct StringInterpolation: StringInterpolationProtocol, Sendable {
        public init(literalCapacity _: Int, interpolationCount _: Int) {
          // Nothing is kept: the message is discarded.
        }

        public mutating func appendLiteral(_: String) {
          // Nothing is kept: the message is discarded.
        }

        public mutating func appendInterpolation<T>(
          _: @autoclosure () -> T,
          format _: FloatFormatting = .fixed(precision: 0),
          privacy _: Privacy = .auto
        ) {
          // Never evaluated, as `os` leaves a message it doesn't record unevaluated.
        }
      }

      public init(stringLiteral _: String) {
        // Nothing is kept: the message is discarded.
      }

      public init(stringInterpolation _: StringInterpolation) {
        // Nothing is kept: the message is discarded.
      }
    }

    /// `os`'s `OSLogPrivacy`, as far as the SDK's log lines name it.
    public struct Privacy: Sendable {
      public static let auto = Self()
      public static let `public` = Self()
      public static let `private` = Self()
    }

    /// `os`'s `OSLogFloatFormatting`, as far as the SDK's log lines name it.
    public struct FloatFormatting: Sendable {
      public static func fixed(precision _: Int) -> Self { Self() }
    }

    public init(subsystem _: String, category _: String) {
      // No log store to open: every message is dropped.
    }

    public func debug(_: Message) {
      // Dropped: there is no log store off Apple platforms.
    }

    public func info(_: Message) {
      // Dropped: there is no log store off Apple platforms.
    }

    public func notice(_: Message) {
      // Dropped: there is no log store off Apple platforms.
    }

    public func warning(_: Message) {
      // Dropped: there is no log store off Apple platforms.
    }

    public func error(_: Message) {
      // Dropped: there is no log store off Apple platforms.
    }

    public func fault(_: Message) {
      // Dropped: there is no log store off Apple platforms.
    }
  }
#endif
