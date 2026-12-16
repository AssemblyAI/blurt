import AppKit
import BlurtEngine
import SwiftUI

/// Keep continuous selection and preserve the exact text, including bullet
/// markers. Only structured results need TextKit's hanging indents.
struct TranscriptText: View {
  private struct StructuredResult: NSViewRepresentable {
    let text: String
    let facet: TranscriptFacet
    private var emphasis: NSFont {
      NSFont.systemFont(ofSize: NSFont.preferredFont(forTextStyle: .body).pointSize, weight: .semibold)
    }

    func makeNSView(context _: Context) -> NSTextView {
      let view = NSTextView()
      view.isEditable = false
      view.drawsBackground = false
      view.textContainer?.lineFragmentPadding = 0
      return view
    }

    func updateNSView(_ view: NSTextView, context _: Context) {
      guard view.string != text else {
        return
      }
      view.textStorage?.setAttributedString(formatted())
    }

    func sizeThatFits(_ proposal: ProposedViewSize, nsView: NSTextView, context _: Context) -> CGSize? {
      guard let width = proposal.width, width.isFinite,
        let container = nsView.textContainer, let layout = nsView.layoutManager
      else {
        return nil
      }
      container.containerSize = CGSize(width: width, height: .greatestFiniteMagnitude)
      layout.ensureLayout(for: container)
      return CGSize(width: width, height: ceil(layout.usedRect(for: container).height))
    }

    /// The transform asks for plain-text labels, lists, and speaker introductions.
    /// Style only those runs, leaving the underlying string untouched.
    private func formatted() -> NSAttributedString {
      let bodyFont = NSFont.preferredFont(forTextStyle: .body)
      let result = NSMutableAttributedString(
        string: text, attributes: [.font: bodyFont, .foregroundColor: NSColor.labelColor]
      )
      var startsGroup = true
      text.enumerateSubstrings(in: text.startIndex..., options: .byLines) { line, range, _, _ in
        guard let line, !line.isEmpty else {
          startsGroup = true
          return
        }
        let style = NSMutableParagraphStyle()
        let span = NSRange(range, in: text)
        if let marker = ["- [ ] ", "- ", "• "].first(where: { line.hasPrefix($0) }) {
          style.headIndent = NSAttributedString(string: marker, attributes: [.font: bodyFont]).size().width
          style.paragraphSpacing = 5
          if facet == .actionItems {
            styleOwner(in: line, marker: marker, offset: span.location, result: result, style: style)
          }
        } else if let length = headingLength(line, startsGroup: startsGroup, hasMore: range.upperBound < text.endIndex)
        {
          style.paragraphSpacingBefore = startsGroup ? 0 : 8
          style.paragraphSpacing = 3
          result.addAttribute(.font, value: emphasis, range: NSRange(location: span.location, length: length))
        }
        result.addAttribute(.paragraphStyle, value: style, range: span)
        startsGroup = false
      }
      return result
    }

    // The checklist ends with the owner. In owner-first bullets,
    // continue wrapped lines under the start of the task.
    private func styleOwner(
      in line: String, marker: String, offset: Int, result: NSMutableAttributedString, style: NSMutableParagraphStyle
    ) {
      let item = line.dropFirst(marker.count)
      guard let split = item.range(of: " — ") else {
        return
      }
      let first = marker == "• "
      let owner = first ? item.startIndex..<split.lowerBound : split.upperBound..<item.endIndex
      var name = NSRange(owner, in: line)
      name.location += offset
      result.addAttribute(.font, value: emphasis, range: name)
      if first {
        let length = line[..<split.upperBound].utf16.count
        let width = result.attributedSubstring(from: NSRange(location: offset, length: length)).size().width
        if width < 140 { style.headIndent = width }
      }
    }

    private func headingLength(_ line: String, startsGroup: Bool, hasMore: Bool) -> Int? {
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

  let text: String
  let facet: TranscriptFacet

  var body: some View {
    switch facet {
    case .full, .plain, .summary, .custom:
      Text(text).textSelection(.enabled)

    case .meetingNotes, .keyPoints, .actionItems, .namedEntities, .speakerSummary, .speakerQuotes:
      StructuredResult(text: text, facet: facet)
        .id(facet)
    }
  }
}
