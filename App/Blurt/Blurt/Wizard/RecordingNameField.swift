import BlurtEngine
import SwiftUI

/// A temporary editor in place of the title. Keep the original snapshot
/// while typing, even if a new automatic title arrives in the meantime.
struct RecordingNameField: View {
  /// A focused menu command carries the selected entry and the editor it opens.
  struct Request {
    let entry: SavedTranscript
    let destination: Binding<SavedTranscript?>

    func callAsFunction() {
      destination.wrappedValue = entry
    }
  }

  let model: TranscriptsModel
  let entry: SavedTranscript
  @Binding var renaming: SavedTranscript?
  @State private var draft = ""
  @FocusState private var focused: Bool

  var body: some View {
    TextField("Recording Name", text: $draft)
      .textFieldStyle(.roundedBorder)
      .accessibilityIdentifier(UITestIdentifiers.recordingNameField)
      .focused($focused)
      .task {
        draft = entry.title
        // Let the list finish selecting the row and dismissing its menu
        // before moving keyboard focus into the field.
        await Task.yield()
        focused = true
      }
      .onSubmit(commit)
      .onExitCommand { renaming = nil }
      .onChange(of: focused) {
        if !focused { commit() }
      }
      // Back or filtering a row away can remove the field before focus changes.
      .onDisappear(perform: commit)
  }

  private func commit() {
    guard renaming?.id == entry.id else {
      return
    }
    model.renameRecording(entry, to: draft)
    renaming = nil
  }
}

extension FocusedValues {
  /// File › Rename for the selected recording or the open one.
  @Entry var renameRecording: RecordingNameField.Request?
}
