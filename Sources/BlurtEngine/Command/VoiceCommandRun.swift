// mutate-not-target: the actor shell around SelectionSpeechRouting (a target); its mutants are log durations and races.

import Foundation
import os

#if os(macOS)
  /// One Control Your Mac command carried out: the plan, each step performed in
  /// order, and the record the developer-mode log keeps of it. Holds no state
  /// of the router's — which job is in flight, the screen read, the last
  /// command, the pill stay there — so it takes only what a command needs: the
  /// planner, the performer, and how a `type` step pastes (the session's
  /// `typeText`, through its injector).
  struct VoiceCommandRun: Sendable {
    /// Pastes a `type` step's text wherever focus is now, answering the phase
    /// a dictation's paste would end in (`DictationSession.typeText`).
    typealias TypeText = @Sendable (String) async throws -> PipelinePhase

    /// The steps a command ran, in order, as it runs them.
    @MainActor
    final class StepLog {
      private(set) var records: [StepRecord] = []

      func add(_ step: String, since started: ContinuousClock.Instant, how: String? = nil, error: String? = nil) {
        let milliseconds = Int((ContinuousClock.now - started).milliseconds)
        records.append(StepRecord(step: step, how: how, milliseconds: milliseconds, error: error))
      }
    }

    static let logger = HostIdentity.current.logger("SelectionSpeech")

    let planner: any VoiceCommandPlanning
    let performer: any VoiceCommandPerforming
    let typeText: TypeText

    /// One command from start to end — the screen read `screen` started, the
    /// plan, each step — as the record the developer-mode log keeps: what the
    /// model saw and answered, how each step ran, and how it ended. Its
    /// outcome is nil only when it ended by being cancelled — a press, or a
    /// newer command — partway: one that failed, or finished, first is logged
    /// as that, however late the cancel came.
    @MainActor
    func execute(_ command: String, screen: Task<ScreenContext, Never>?) async -> DictationLog.CommandRecord {
      let began = ContinuousClock.now
      let trace = PlanTrace()
      let ran = StepLog()
      var context = ScreenContext(appName: nil)
      var steps: [VoiceCommandStep] = []
      var failure: (kind: String, text: String)?
      var outcome: OverlayUIState?
      do {
        // Never planned, nor its screen read waited for: a command that long
        // is something overheard.
        guard command.wordCount <= VoiceCommandStep.maxCommandWords else {
          screen?.cancel()
          throw VoiceCommandError.commandTooLong
        }
        context = await screen?.value ?? ScreenContext(appName: nil)
        steps = try await planner.plan(command, context: context, trace: trace)
        // The step kinds and counts in public; the command, the app and
        // what each step names (an app, a menu path, a link) private.
        Self.logger.info(
          "command with \(context.elements.count) elements planned \(steps.map(\.action.rawValue).joined(separator: ", "), privacy: .public): \(command, privacy: .private) in \(context.appName ?? "no app", privacy: .private) as \(String(describing: steps), privacy: .private)"
        )
        outcome = try await perform(steps, in: context, recording: ran)
      } catch  where !error.isAbandonment {
        // A cancellation-shaped error on a task nobody cancelled (a request
        // the system dropped) is a failure like any other, and says so.
        // The kind in public, the words private: a command's errors carry
        // what the plan named — a refused link's whole URL, an app, a label.
        Self.logger.error(
          "command failed (\(Self.logName(of: error), privacy: .public)): \(error.localizedDescription, privacy: .private)"
        )
        failure = (Self.logName(of: error), error.localizedDescription)
        outcome = Self.failure(error)
      } catch {
        // A cancelled request answers `URLError.cancelled`, not
        // `CancellationError`: a command a press abandoned, not a failure
        // (`Error.isAbandonment`).
      }
      return DictationLog.CommandRecord(
        command: command,
        context: context,
        steps: steps,
        outcome: outcome,
        failure: failure,
        duration: ContinuousClock.now - began,
        ran: ran.records,
        trace: trace.snapshot
      )
    }

    /// The steps in order, checking for a press's cancel before each, each
    /// recorded into `ran` as it goes — how it was carried out, how long it
    /// took, the error that stopped it — for the developer-mode log. A typed
    /// step that only reached the clipboard ends the command there, as Copied:
    /// the steps after it assumed the words were in the field.
    @MainActor
    func perform(
      _ steps: [VoiceCommandStep],
      in context: ScreenContext,
      recording ran: StepLog
    ) async throws -> OverlayUIState {
      for (index, step) in steps.enumerated() {
        try Task.checkCancellation()
        // A beat between steps, so the app has handled one before the next
        // lands — none after the last, which would only hold back "Done".
        if index > 0 { try await Task.sleep(for: performer.settle) }
        let line = step.logLine(in: context)
        let started = ContinuousClock.now
        do {
          guard case .type(let text) = step else {
            ran.add(line, since: started, how: try await performer.perform(step))
            continue
          }
          let pasted = try await typeText(text)
          guard case .pasted = pasted else {
            ran.add(line, since: started, how: "copied: nothing editable focused")
            return pasted.overlayState
          }
          ran.add(line, since: started, how: "pasted")
        } catch {
          // The same rule `execute` applies to the command: a step a dropped
          // request stopped failed, and its record says why.
          if !error.isAbandonment { ran.add(line, since: started, error: error.localizedDescription) }
          throw error
        }
      }
      return .done
    }
  }

  extension VoiceCommandRun {
    /// A run whose `type` steps paste through `session`'s injector, where
    /// focus is now (`DictationSession.typeText`): the router's. In an
    /// extension so the memberwise initializer, which takes any `typeText`,
    /// stays for a test.
    init(
      planner: any VoiceCommandPlanning,
      performer: any VoiceCommandPerforming,
      typingThrough session: DictationSession
    ) {
      self.init(planner: planner, performer: performer) { text in try await session.typeText(text) }
    }
  }
#endif
