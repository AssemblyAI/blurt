import BlurtiOSCore
import SwiftUI

/// Each tab keeps its navigation and drafts when the user switches tabs.
struct MainView: View {
  var coordinator: DictationCoordinator
  @State private var navigation = AppNavigation()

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
    .tabBarMinimizeBehavior(.onScrollDown)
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
    .onOpenURL { url in
      if url == BlurtShared.settingsURL {
        navigation.request(.settings)
        return
      }
      if url == BlurtShared.wordsURL {
        navigation.request(.words)
        return
      }
      if TermPack.looksLikePack(url) {
        navigation.tab = .words
        coordinator.handle(url)
      }
    }
  }
}
