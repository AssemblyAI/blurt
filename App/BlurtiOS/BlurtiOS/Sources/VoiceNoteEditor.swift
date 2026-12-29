import BlurtDesign
import BlurtEngine
import BlurtiOSCore
import SwiftUI
import UIKit

/// A draft belongs to the editor until Save, even across multiple keyboard recordings.
struct VoiceNoteEditor: View {
  /// Where `TextEditor` draws its first character: UITextView's default text
  /// container inset and line fragment padding. The placeholder has to match,
  /// or the text jumps on the first keystroke.
  private static let textInset = CGSize(width: 5, height: 8)  // literal-ok: UITextView geometry

  let save: (String) -> Void
  @Environment(\.scenePhase)
  private var scenePhase
  @State private var text = ""
  @FocusState private var focused: Bool

  var body: some View {
    let hasText = text.trimmedNonEmpty() != nil
    let keepAwake = scenePhase == .active && focused
    TextEditor(text: $text)
      .textContentType(.blurtVoiceNote)
      .focused($focused)
      .accessibilityLabel("Voice note")
      .accessibilityHint("Type a note or use the Blurt keyboard to dictate.")
      .overlay(alignment: .topLeading) { placeholder }
      .padding(.horizontal)
      .frame(maxWidth: DesignTokens.Metrics.appReadableWidth)
      .navigationTitle("New Voice Note")
      .navigationBarTitleDisplayMode(.inline)
      // Keep the editor on Library's navigation stack while the keyboard
      // opens Words or Settings. Cancel confirms before discarding a draft.
      .navigationBarBackButtonHidden()
      .toolbar(.hidden, for: .tabBar)
      .onAppear { focused = true }
      .onChange(of: keepAwake, initial: true) { _, awake in
        UIApplication.shared.isIdleTimerDisabled = awake
      }
      .onDisappear { UIApplication.shared.isIdleTimerDisabled = false }
      .draftActions(hasChanges: hasText, canSave: hasText) { save(text) }
  }

  @ViewBuilder private var placeholder: some View {
    if text.isEmpty {
      Text("Type or dictate a note")
        .foregroundStyle(BlurtBrand.muted)
        .padding(.vertical, Self.textInset.height)
        .padding(.horizontal, Self.textInset.width)
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }
  }
}
