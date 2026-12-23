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
      unsafe view.textContainer?.lineFragmentPadding = 0
      return view
    }

    func updateNSView(_ view: NSTextView, context _: Context) {
      guard view.string != text else {
        return
      }
      unsafe view.textStorage?.setAttributedString(formatted())
    }

    func sizeThatFits(_ proposal: ProposedViewSize, nsView: NSTextView, context _: Context) -> CGSize? {
      guard let width = proposal.width, width.isFinite,
        let container = unsafe nsView.textContainer, let layout = unsafe nsView.layoutManager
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
      for paragraph in TranscriptParagraph.parse(text, facet: facet) {
        let style = NSMutableParagraphStyle()
        switch paragraph.kind {
        case .body:
          break

        case let .bullet(marker, owner, taskPrefix):
          style.headIndent = NSAttributedString(string: marker, attributes: [.font: bodyFont]).size().width
          style.paragraphSpacing = 5
          if let owner { result.addAttribute(.font, value: emphasis, range: owner) }
          if let taskPrefix {
            let width = result.attributedSubstring(from: taskPrefix).size().width
            if width < 140 { style.headIndent = width }
          }

        case let .heading(label, startsGroup):
          style.paragraphSpacingBefore = startsGroup ? 0 : 8
          style.paragraphSpacing = 3
          result.addAttribute(.font, value: emphasis, range: label)
        }
        result.addAttribute(.paragraphStyle, value: style, range: paragraph.range)
      }
      return result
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
