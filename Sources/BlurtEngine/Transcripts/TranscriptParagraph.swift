public import Foundation

/// Semantic ranges in the unchanged transform result. All offsets are UTF-16
/// positions in the full string, including any line breaks before this paragraph.
public struct TranscriptParagraph: Sendable, Equatable {
  public enum Kind: Sendable, Equatable {
    case body
    case heading(label: NSRange, startsGroup: Bool)
    case bullet(marker: String, owner: NSRange?, taskPrefix: NSRange?)
  }

  public let range: NSRange
  public let kind: Kind

  public static func parse(_ text: String, facet: TranscriptFacet) -> [Self] {
    var paragraphs: [Self] = []
    var startsGroup = true
    text.enumerateSubstrings(in: text.startIndex..., options: .byLines) { line, range, _, _ in
      guard let line, !line.isEmpty else {
        startsGroup = true
        return
      }
      let span = NSRange(range, in: text)
      let role: Kind
      if let marker = ["- [ ] ", "- ", "• "].first(where: { line.hasPrefix($0) }) {
        role = bullet(line, marker: marker, facet: facet, offset: span.location)
      } else if let length = headingLength(
        line, facet: facet, startsGroup: startsGroup, hasMore: range.upperBound < text.endIndex
      ) {
        role = .heading(label: NSRange(location: span.location, length: length), startsGroup: startsGroup)
      } else {
        role = .body
      }
      paragraphs.append(Self(range: span, kind: role))
      startsGroup = false
    }
    return paragraphs
  }

  /// Checklists end with the owner. A round bullet starts with the owner,
  /// so the renderer may align continuation lines with the task.
  private static func bullet(_ line: String, marker: String, facet: TranscriptFacet, offset: Int) -> Kind {
    let item = line.dropFirst(marker.count)
    let first = marker == "• "
    // The task itself can contain dashes. The owner is before the first
    // delimiter for a round bullet, but after the last for a checklist.
    guard facet == .actionItems,
      let split = item.range(of: " — ", options: first ? [] : .backwards)
    else {
      return .bullet(marker: marker, owner: nil, taskPrefix: nil)
    }
    let owner = first ? item.startIndex..<split.lowerBound : split.upperBound..<item.endIndex
    var name = NSRange(owner, in: line)
    name.location += offset
    let prefix = first ? NSRange(location: offset, length: line[..<split.upperBound].utf16.count) : nil
    return .bullet(marker: marker, owner: name, taskPrefix: prefix)
  }

  private static func headingLength(_ line: String, facet: TranscriptFacet, startsGroup: Bool, hasMore: Bool) -> Int? {
    guard facet != .actionItems, facet != .keyPoints else {
      return nil
    }
    if facet == .speakerQuotes || facet == .speakerSummary, let colon = line.firstIndex(of: ":") {
      let prefix = line[...colon]
      return prefix.count <= 50 ? prefix.utf16.count : nil
    }
    guard hasMore, line.count <= 60, let last = line.last, !".!?…”".contains(last),
      startsGroup || facet == .meetingNotes || line.hasSuffix(":")
    else {
      return nil
    }
    return line.utf16.count
  }
}
