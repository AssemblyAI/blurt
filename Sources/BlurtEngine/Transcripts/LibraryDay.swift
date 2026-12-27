public import Foundation

/// One day's entries under its heading — "Today", "Yesterday", a weekday
/// within the week, then the date — each with its row's details.
public struct LibraryDay: Identifiable, Sendable {
  /// One entry as the list shows it.
  public struct Row: Sendable {
    public let entry: SavedTranscript
    public let details: String
  }

  /// The day's start, in the calendar it was grouped in.
  public let id: Date
  public let title: String
  public internal(set) var rows: [Row]

  /// `entries` (newest first) split into runs by calendar day, order kept,
  /// each row's details from `details`. Headed by `now` throughout, so one
  /// grouping can't straddle midnight with two answers.
  public static func group(
    _ entries: [SavedTranscript],
    now: Date,
    calendar: Calendar = .current,
    locale: Locale = .autoupdatingCurrent,
    details: (SavedTranscript) -> String
  ) -> [Self] {
    var days: [Self] = []
    for entry in entries {
      let day = calendar.startOfDay(for: entry.date)
      let row = Row(entry: entry, details: details(entry))
      if days.last?.id == day {
        days[days.count - 1].rows.append(row)
      } else {
        let heading = title(for: day, now: now, calendar: calendar, locale: locale)
        days.append(Self(id: day, title: heading, rows: [row]))
      }
    }
    return days
  }

  /// The heading for `day`, as seen at `now`.
  static func title(for day: Date, now: Date, calendar: Calendar, locale: Locale) -> String {
    let today = calendar.startOfDay(for: now)
    let daysAgo = calendar.dateComponents([.day], from: day, to: today).day ?? 0
    let style = Date.FormatStyle(locale: locale, calendar: calendar, timeZone: calendar.timeZone)
    switch daysAgo {
    case 0:
      return "Today"

    case 1:
      return "Yesterday"

    case 2..<7:
      return day.formatted(style.weekday(.wide))

    default:
      guard calendar.isDate(day, equalTo: now, toGranularity: .year) else {
        return day.formatted(
          Date.FormatStyle(date: .long, time: .omitted, locale: locale, calendar: calendar, timeZone: calendar.timeZone)
        )
      }
      return day.formatted(style.month(.wide).day())
    }
  }

  /// "Dictation · Formal · 412 words", "Recording · 6,120 words", "Ask About
  /// Selection" — no count for a spoken entry, whose text is what was read
  /// rather than what was said; "Recording · Not transcribed" for one with no
  /// transcript yet, or "· Couldn’t transcribe" when `failed` says its run
  /// ended without one, and "· Incomplete" after the count of one cut short. A single-kind list can omit the name by returning an empty string.
  public static func details(
    of entry: SavedTranscript, failed: Bool = false, kindName: (LibraryKind) -> String
  ) -> String {
    let kind = LibraryKind(entry)
    let words: String? =
      switch (kind, entry.wordCount) {
      case (.readAloud, _), (.ask, _), (_, 0):
        nil

      case (_, 1):
        "1 word"

      case (_, let count):
        "\(count.formatted()) words"
      }
    let status = entry.needsTranscription ? (failed ? "Couldn’t transcribe" : "Not transcribed") : words
    let name = kindName(kind)
    return [name.isEmpty ? nil : name, entry.style, status, entry.isCutShort ? "Incomplete" : nil].compactMap(\.self)
      .joined(separator: " · ")
  }
}

extension [LibraryDay] {
  /// Whether any day lists the entry `id`: a selection the filter or search
  /// now hides is dropped, so Delete and ⌘C can't act on what isn't on screen.
  public func lists(_ id: SavedTranscript.ID) -> Bool {
    contains { $0.rows.contains { $0.entry.id == id } }
  }

  /// What takes the selection once the entry `id` is deleted, as Mac lists
  /// do: the next row, else the one before, so Delete can carry on down the
  /// list. Nil when nothing's left, or `id` wasn't listed.
  public func selection(afterDeleting id: SavedTranscript.ID) -> SavedTranscript.ID? {
    let ids = flatMap(\.rows).map(\.entry.id)
    guard let index = ids.firstIndex(of: id) else {
      return nil
    }
    return ids.indices.contains(index + 1) ? ids[index + 1] : index > 0 ? ids[index - 1] : nil
  }
}
