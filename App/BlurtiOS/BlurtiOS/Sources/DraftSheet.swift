import BlurtiOSCore
import SwiftUI

/// Present the prompt on the editor itself, above any underlying Settings sheet.
private struct DraftSheet: ViewModifier {
  let hasChanges: Bool
  @Environment(AppNavigation.self)
  private var navigation: AppNavigation?

  func body(content: Content) -> some View {
    content
      .interactiveDismissDisabled(hasChanges)
      .onChange(of: hasChanges, initial: true) { _, changed in navigation?.hasUnsavedSheet = changed }
      .onDisappear {
        navigation?.hasUnsavedSheet = false
        navigation?.pending = nil
      }
      .alert(
        "Discard changes?",
        isPresented: Binding(
          get: { navigation?.pending != nil },
          set: { if !$0 { navigation?.pending = nil } }
        ),
        presenting: navigation?.pending
      ) { link in
        Button("Discard Changes", role: .destructive) { navigation?.open(link) }
        Button("Keep Editing", role: .cancel) { navigation?.pending = nil }
      } message: { link in
        Text(link == .settings ? "Opening Settings will discard this draft." : "Opening Words will discard this draft.")
      }
  }
}

extension View {
  func draftSheet(hasChanges: Bool) -> some View {
    modifier(DraftSheet(hasChanges: hasChanges))
  }
}
