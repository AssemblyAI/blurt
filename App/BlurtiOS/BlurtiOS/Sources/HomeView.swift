import AVFoundation
import BlurtEngine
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
  @State private var fitsOnScreen = false
  @State private var recentLimit = RecentDictations.displayCapacity
  @State private var rowHeight: CGFloat = 0
  @Environment(\.dynamicTypeSize)
  private var typeSize

  /// The card's words come off the window's own record — the one the keyboard
  /// decides on — and the failure the coordinator is holding for a moment.
  private var status: HomeStatus {
    coordinator.homeStatus(microphoneGranted: microphoneGranted, keyboardSeen: keyboardSeen)
  }

  var body: some View {
    NavigationStack {
      List {
        HomeHero(coordinator: coordinator, status: status, showSettings: showSettings)
        RecentSection(coordinator: coordinator, selected: $selected, limit: recentLimit, rowHeight: $rowHeight)
        StatsCard()
      }
      .navigationTitle("Dictation")
      .navigationBarTitleDisplayMode(.large)
      .tabContentMargins()
      .scrollDisabled(fitsOnScreen)
      .onChange(of: typeSize) {
        rowHeight = 0
        recentLimit = RecentDictations.displayCapacity
      }
      .onScrollGeometryChange(for: CGFloat.self) { geometry in
        geometry.containerSize.height - geometry.contentInsets.top - geometry.contentInsets.bottom
          - geometry.contentSize.height
      } action: { _, room in
        fitRecentRows(room: room)
      }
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

  /// Leave the session controls, All Time and the tab bar at their natural
  /// sizes. Keep the latest entry reachable even if large text needs scrolling.
  private func fitRecentRows(room: CGFloat) {
    fitsOnScreen = room >= 0
    let available = min(coordinator.library.entries.count, RecentDictations.displayCapacity)
    guard available > 0 else {
      return
    }
    let shown = min(available, recentLimit)
    if room < 0, shown > 1 {
      recentLimit = shown - 1
    } else if rowHeight > 0, room >= rowHeight, shown < available {
      recentLimit = shown + 1
    }
  }

  private func refreshStatus() {
    microphoneGranted = AVAudioApplication.shared.recordPermission == .granted
    keyboardSeen = coordinator.store.keyboardEverSeen
    coordinator.apiKey.refreshStatus()
  }
}
