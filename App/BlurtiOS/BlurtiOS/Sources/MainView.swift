import BlurtiOSCore
import SwiftUI

/// Each tab keeps its navigation and drafts when the user switches tabs.
struct MainView: View {
  var coordinator: DictationCoordinator
  @Environment(\.scenePhase)
  private var scenePhase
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
    // The keyboard's `blurt://start` is about the listening window, which the
    // Dictate tab shows; a key-term list lands on Words, where it's added.
    .onOpenURL { url in
      if url == BlurtShared.settingsURL {
        navigation.request(.settings)
        return
      }
      if url == BlurtShared.wordsURL {
        navigation.request(.words)
        return
      }
      navigation.tab = TermPack.looksLikePack(url) ? .words : .dictate
      coordinator.handle(url)
    }
    // Resume an existing session or hands-free dictation after foregrounding.
    .task { await coordinator.startSessionIfReady() }
    .onChange(of: scenePhase) { _, phase in
      if phase == .active { Task { await coordinator.startSessionIfReady() } }
    }
  }
}
