#if DEBUG
  import BlurtEngine

  #if canImport(StateReporting)
    import Foundation
    import MetricKit
    import OSLog
    import StateReporting
  #endif

  /// A fixed vocabulary shared by the apps and keyboard. A phase's associated
  /// values can contain text or errors and must never reach the system report.
  enum DictationActivity: String {
    case idle, listening, connecting, recording, transcribing, inserting

    init(_ phase: PipelinePhase, listening: Bool = false) {
      switch phase {
      case .connecting:
        self = .connecting

      case .recording:
        self = .recording

      case .transcribing:
        self = .transcribing

      case .injecting:
        self = .inserting

      case .idle, .pasted, .noTarget, .cancelled, .failed, .handedBack:
        self = listening ? .listening : .idle
      }
    }

    func report() {
      #if canImport(StateReporting)
        if #available(iOS 27, macOS 27, *) {
          PerformanceDiagnostics.shared.transition(to: self)
        }
      #endif
    }
  }

  #if canImport(StateReporting)
    extension DictationActivity {
      /// One consumer per process. Keep only counts in memory. Each Console
      /// entry records the reporting process and the subject (the app may
      /// receive a diagnostic for its extension), never the report or stack.
      @available(iOS 27, macOS 27, *)
      @MainActor
      private final class PerformanceDiagnostics {
        static let shared = PerformanceDiagnostics()

        private static let domain: StateReportingDomain = "com.assemblyai.blurt.dictation"

        private let reporter = StateReporter.reporter(for: PerformanceDiagnostics.domain.rawValue)
        private let log = Logger(subsystem: "com.assemblyai.blurt", category: "Performance")
        private var current: DictationActivity?
        private var counts: [String: Int] = [:]

        private init() {
          let manager = MetricManager(enabledStateReportingDomains: [Self.domain])
          Task {
            for await report in manager.diagnosticReports {
              record(report)
            }
          }
        }

        func transition(to activity: DictationActivity) {
          guard current != activity else {
            return
          }
          current = activity
          reporter.reportTransition(to: activity.rawValue)
        }

        private func record(_ report: DiagnosticReport) {
          let event: String
          switch report.result {
          #if os(iOS)
            case .memoryException:
              event = "memory-limit"
          #endif

          case .hang:
            event = "hang"

          case .crash:
            event = "crash"

          default:
            return
          }

          let source = report.environment.bundleIdentifier.hasSuffix(".keyboard") ? "keyboard" : "app"
          let label = report.environment.states.first { $0.domain == Self.domain.rawValue }?.label
          let activity = label.flatMap(DictationActivity.init(rawValue:))?.rawValue ?? "unknown"
          let build = Int(report.environment.applicationBuildVersion) ?? 0
          let key = "\(source) build=\(build) event=\(event) phase=\(activity)"
          counts[key, default: 0] += 1
          log.notice("\(key, privacy: .public) count=\(self.counts[key, default: 0])")
        }
      }
    }
  #endif
#endif
