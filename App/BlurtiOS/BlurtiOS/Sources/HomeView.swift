import BlurtDesign
import BlurtEngine
import BlurtiOSCore
import SwiftUI

/// Lead with the action the keyboard needs. Statistics follow the workspace.
struct HomeView: View {
  var coordinator: DictationCoordinator
  /// Opens Settings, which `MainView` presents over every tab.
  let showSettings: () -> Void
  private var checklist = SetupChecklist()
  // periphery:ignore - projected value ($selected) drives RecentSection and navigationDestination.
  @State private var selected: UUID?
  @State private var fitsOnScreen = false
  @State private var recentLimit = RecentDictations.displayCapacity
  @State private var rowHeight: CGFloat = 0
  @Environment(\.dynamicTypeSize)
  private var typeSize
  @Environment(\.verticalSizeClass)
  private var verticalSizeClass

  var body: some View {
    NavigationStack {
      List {
        setupSection
        RecentSection(coordinator: coordinator, selected: $selected, limit: recentLimit, rowHeight: $rowHeight)
        StatsCard()
      }
      .navigationTitle("Dictation")
      .navigationBarTitleDisplayMode(.large)
      .tabContentMargins()
      .scrollDisabled(fitsOnScreen)
      .onChange(of: typeSize) { resetRecentFit() }
      .onChange(of: verticalSizeClass) { resetRecentFit() }
      .onChange(of: coordinator.library.entries.count) { resetRecentFit() }
      .onScrollGeometryChange(for: CGFloat.self) { geometry in
        geometry.containerSize.height - geometry.contentInsets.top - geometry.contentInsets.bottom
          - geometry.contentSize.height
      } action: { _, room in
        fitRecentRows(room: room)
      }
      .navigationDestination(item: $selected) { id in
        DictationDetail(id: id, library: coordinator.library)
      }
      .toolbar {
        ToolbarItem(placement: .topBarTrailing) { SettingsButton(action: showSettings) }
      }
    }
  }

  @ViewBuilder private var setupSection: some View {
    let steps = checklist.steps(for: coordinator)
    if !coordinator.connected || !steps.complete {
      Section {
        Button(coordinator.apiKey.isKeyRejected ? "Reconnect to AssemblyAI" : "Finish Setup", action: showSettings)
      } footer: {
        if coordinator.connected, let summary = steps.nextStepSummary {
          Text(summary)
            .foregroundStyle(BlurtBrand.muted)
        }
      }
    }
  }

  init(coordinator: DictationCoordinator, showSettings: @escaping () -> Void) {
    self.coordinator = coordinator
    self.showSettings = showSettings
  }

  private func resetRecentFit() {
    rowHeight = 0
    recentLimit = RecentDictations.displayCapacity
  }

  /// Leave setup, All Time and the tab bar at their natural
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
}
