import BlurtDesign
import BlurtEngine
import BlurtiOSCore
import SwiftUI

/// A draft belongs to the editor until Save, even across multiple keyboard recordings.
struct VoiceNoteEditor: View {
  let save: (String) -> Void
  @Environment(\.dismiss)
  private var dismiss
  @State private var text = ""
  @FocusState private var focused: Bool

  var body: some View {
    let hasText = text.trimmedNonEmpty() != nil
    TextEditor(text: $text)
      .textContentType(.blurtVoiceNote)
      .focused($focused)
      .accessibilityLabel("Voice note")
      .accessibilityHint("Type or tap Start on the Blurt keyboard to dictate.")
      .overlay(alignment: .topLeading) { placeholder }
      .padding(.horizontal)
      .navigationTitle("New Voice Note")
      .navigationBarTitleDisplayMode(.inline)
      // Keep the editor on Library's navigation stack while the keyboard
      // opens Words or Settings. Cancel confirms before discarding a draft.
      .navigationBarBackButtonHidden()
      .toolbar(.hidden, for: .tabBar)
      .onAppear { focused = true }
      .toolbar {
        ToolbarItem(placement: .cancellationAction) { DraftCancelButton(hasChanges: hasText) }
        ToolbarItem(placement: .confirmationAction) {
          Button("Save") {
            save(text)
            dismiss()
          }
          .confirmAction()
          .disabled(!hasText)
        }
      }
  }

  @ViewBuilder private var placeholder: some View {
    if text.isEmpty {
      Text("Type or dictate a note…")
        .foregroundStyle(BlurtBrand.muted)
        .padding(.vertical, DesignTokens.Metrics.appFormInset)
        .padding(.horizontal, DesignTokens.Metrics.appLineGap)
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }
  }
}
