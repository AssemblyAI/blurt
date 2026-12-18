import BlurtiOSCore
import SwiftUI

/// Each tab keeps its navigation and drafts when the user switches tabs.
struct MainView: View {
  private enum Destination { case dictate, library, words }

  var coordinator: DictationCoordinator
  @Environment(\.scenePhase)
  private var scenePhase
  @State private var tab = Destination.dictate
  @State private var showsSettings = false

  var body: some View {
    TabView(selection: $tab) {
      Tab("Dictation", systemImage: "mic.fill", value: .dictate) {
        HomeView(coordinator: coordinator) { showsSettings = true }
      }
      Tab("Library", systemImage: "tray.full.fill", value: .library) {
        LibraryView(library: coordinator.library) { showsSettings = true }
      }
      Tab("Words", systemImage: "book.closed.fill", value: .words) {
        WordsView(coordinator: coordinator) { showsSettings = true }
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
    .sheet(isPresented: $showsSettings) { SettingsView(coordinator: coordinator) }
    // The keyboard's `blurt://start` is about the listening window, which the
    // Dictate tab shows; a key-term list lands on Words, where it's added.
    .onOpenURL { url in
      if url == BlurtShared.settingsURL {
        showsSettings = true
        return
      }
      if url == BlurtShared.wordsURL {
        showsSettings = false
        tab = .words
        return
      }
      tab = TermPack.looksLikePack(url) ? .words : .dictate
      coordinator.handle(url)
    }
    // Resume an existing session or hands-free dictation after foregrounding.
    .task { await coordinator.startSessionIfReady() }
    .onChange(of: scenePhase) { _, phase in
      if phase == .active { Task { await coordinator.startSessionIfReady() } }
    }
  }
}
