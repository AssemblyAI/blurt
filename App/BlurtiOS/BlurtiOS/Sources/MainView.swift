import BlurtiOSCore
import SwiftUI

/// Each tab keeps its navigation and drafts when the user switches tabs.
struct MainView: View {
  var coordinator: DictationCoordinator
  @Bindable var navigation: AppNavigation
  @Environment(\.dynamicTypeSize)
  private var typeSize

  var body: some View {
    TabView(selection: $navigation.tab) {
      Tab("Dictation", systemImage: "mic.fill", value: .dictate) {
        HomeView(coordinator: coordinator) { navigation.showsSettings = true }
      }
      Tab("Library", systemImage: "tray.full.fill", value: .library) {
        LibraryView(library: coordinator.library) { navigation.showsSettings = true }
      }
      Tab("Words", systemImage: "book.closed.fill", value: .words) {
        WordsView(coordinator: coordinator) { navigation.showsSettings = true }
      }
    }
    .tabBarMinimizeBehavior(typeSize.isAccessibilitySize ? .never : .onScrollDown)
    .alert(
      "Couldn’t Save Library Changes",
      isPresented: Binding(get: { coordinator.library.saveFailed }, set: { coordinator.library.saveFailed = $0 })
    ) {
      Button("Try Again") { coordinator.library.save() }
      Button("Cancel", role: .cancel) {
        // Dismiss the alert without changing the library.
      }
    } message: {
      Text("Check the available storage on this device and try again.")
    }
    .sheet(isPresented: $navigation.showsSettings) { SettingsView(coordinator: coordinator) }
    .environment(navigation)
  }
}
