import SwiftUI

/// A spinner beside a word on what it's waiting for: the page's waits that
/// nothing measures — a recording finishing, a task result on its way. A file
/// or recording going up has a bar instead (`TranscriptionProgress`).
struct ProgressLine: View {
  let title: String

  var body: some View {
    HStack(spacing: 8) {
      ProgressView().controlSize(.small)
      Text(title)
        .foregroundStyle(.secondary)
        .fixedSize(horizontal: false, vertical: true)
    }
  }

  init(_ title: String) { self.title = title }
}
