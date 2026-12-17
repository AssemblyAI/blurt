import AVFoundation
import BlurtiOSCore
import SwiftUI

/// Lead with the action the keyboard needs. Statistics follow the workspace.
struct HomeView: View {
  var coordinator: DictationCoordinator
  /// Opens Settings, which `MainView` presents over every tab.
  let showSettings: () -> Void
  @Environment(\.scenePhase)
  private var scenePhase
  @State private var microphoneGranted = AVAudioApplication.shared.recordPermission == .granted
  @State private var selected: UUID?
  @State private var keyboardSeen: Bool

  /// The card's words come off the window's own record — the one the keyboard
  /// decides on — and the failure the coordinator is holding for a moment.
  private var status: HomeStatus {
    coordinator.homeStatus(microphoneGranted: microphoneGranted, keyboardSeen: keyboardSeen)
  }

  var body: some View {
    NavigationStack {
      List {
        HomeHero(coordinator: coordinator, status: status, showSettings: showSettings)
        RecentSection(coordinator: coordinator, selected: $selected)
        StatsCard()
      }
      .navigationTitle("Dictation")
      .navigationBarTitleDisplayMode(.large)
      .tabContentMargins()
      .navigationDestination(item: $selected) { id in
        if let entry = coordinator.library.entries.first(where: { $0.id == id }) {
          DictationDetail(entry: entry) { coordinator.library.delete(id) }
        }
      }
      .toolbar {
        ToolbarItem(placement: .topBarTrailing) { SettingsButton(action: showSettings) }
      }
      .onChange(of: scenePhase) { _, phase in
        if phase == .active { refreshStatus() }
      }
    }
  }

  init(coordinator: DictationCoordinator, showSettings: @escaping () -> Void) {
    self.coordinator = coordinator
    self.showSettings = showSettings
    _keyboardSeen = State(initialValue: coordinator.store.keyboardEverSeen)
  }

  private func refreshStatus() {
    microphoneGranted = AVAudioApplication.shared.recordPermission == .granted
    keyboardSeen = coordinator.store.keyboardEverSeen
    coordinator.apiKey.refreshStatus()
  }
}
