import AppKit
import BlurtEngine
import OSLog
import SwiftUI

/// The Advanced pane's developer-mode switch.
///
/// Developer mode is an opt-in: while on, every completed dictation is appended
/// to the local JSONL log and every failed one to a sibling error log (see
/// `DictationLog` — both gates read the same default this toggle writes), and
/// the section grows a "Show Logs in Finder" row and a footer naming where the
/// logs live.
struct MaintenanceSection: View {
  @AppStorage(setting: .developerMode)
  private var developerMode: Bool

  var body: some View {
    Section {
      SettingLabel(
        title: "Developer mode",
        systemImage: "hammer",
        subtitle: "Save dictations, commands, and errors in logs on this Mac."
      )
      .toggle(isOn: $developerMode)
      .accessibilityIdentifier(UITestIdentifiers.developerToggle)
      if developerMode {
        SettingRow(title: "Logs", systemImage: "doc.text.magnifyingglass") {
          Button("Show in Finder", action: showLogs)
            .accessibilityIdentifier(UITestIdentifiers.developerShowLogs)
        }
      }
    } header: {
      Text("Troubleshooting")
    } footer: {
      if developerMode {
        // One selectable path per line, from the same URLs the writers use.
        VStack(alignment: .leading, spacing: 2) {
          Text(DictationLog.defaultDisplayPath)
          Text(DictationLog.defaultCommandDisplayPath)
          Text(DictationLog.defaultErrorDisplayPath)
        }
        .textSelection(.enabled)
      }
    }
  }

  /// Reveals the dictation log in Finder, selected in its folder, as "Show in
  /// Finder" does everywhere. Before the first entry lands there is no file to
  /// select, and a button that silently did nothing right after the switch went
  /// on would read as broken — so the directory is created if need be and
  /// opened instead (the reset sweep removes it again once it's empty).
  private func showLogs() {
    let log = DictationLog.defaultURL
    if FileManager.default.fileExists(atPath: log.path(percentEncoded: false)) {
      NSWorkspace.shared.activateFileViewerSelecting([log])
      return
    }
    let directory = log.deletingLastPathComponent()
    do {
      try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
      NSWorkspace.shared.open(directory)
    } catch {
      HostIdentity.current.logger("Maintenance").error("Could not create logs directory.")
    }
  }
}
