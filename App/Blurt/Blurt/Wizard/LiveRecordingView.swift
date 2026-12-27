import BlurtEngine
import SwiftUI

/// The sheet while recording: a red dot and the elapsed time, the
/// transcript as it streams in — settled turns in full, the words being spoken
/// now in secondary — following the newest line, and Stop (the default) beside
/// Discard…, which asks first: a recording thrown away is gone.
struct LiveRecordingView: View {
  var model: TranscriptsModel
  @State private var isConfirmingDiscard = false

  private var finishing: Bool { model.state == .finishingRecording }

  var body: some View {
    if finishing {
      ProgressLine("Finishing recording…")
    } else {
      timer
      if model.liveTextLost { liveTextNotice }
    }
    transcript
    if !finishing { controls }
  }

  private var timer: some View {
    HStack(spacing: 8) {
      // Still on purpose: a repeating symbol effect redraws every frame, about
      // 30% CPU for as long as the recording runs. The clock shows it's live.
      Image(systemName: model.isPaused ? "pause.circle.fill" : "record.circle.fill")
        .foregroundStyle(model.isPaused ? AnyShapeStyle(.secondary) : AnyShapeStyle(.red))
        .accessibilityHidden(true)
      // The system's own running clock: it redraws itself, holds still while
      // paused, and shows hours once there are any.
      Text(
        "\(model.isPaused ? "Paused" : "Recording") \(Text(timerInterval: model.clockStart...Date.distantFuture, pauseTime: model.pausedAt, countsDown: false))"
      )
      .monospacedDigit()
      .font(.headline)
      Spacer()
    }
  }

  private var liveTextNotice: some View {
    Label(
      "Live transcription stopped. Blurt is still recording and will transcribe the audio when you stop.",
      systemImage: "exclamationmark.triangle"
    )
    .font(.callout)
    .foregroundStyle(.secondary)
    .fixedSize(horizontal: false, vertical: true)
  }

  private var transcript: some View {
    ScrollView {
      Group {
        if model.live.finals.isEmpty, model.live.partial == nil {
          if !finishing, !model.isPaused, !model.liveTextLost {
            Text(UITestIdentifiers.liveRecordingListening).foregroundStyle(.secondary)
          }
        } else {
          VStack(alignment: .leading, spacing: 6) {
            SpeakerTurnsView(turns: model.live.speakerTurns).equatable()
            // The words being spoken now: shown last, dimmed.
            if let partial = model.live.partial {
              Text(partial).foregroundStyle(.secondary).padding(.horizontal, 8)
            }
          }
        }
      }
      .textSelection(.enabled)
      .frame(maxWidth: .infinity, alignment: .leading)
      .padding(.vertical, 4)
    }
    // Follows the newest line as the transcript grows.
    .defaultScrollAnchor(.top, for: .alignment)
    .defaultScrollAnchor(.bottom, for: .sizeChanges)
    .textAreaSurface()
  }

  private var controls: some View {
    HStack {
      Button("Discard…", role: .destructive) { isConfirmingDiscard = true }
        .accessibilityIdentifier(UITestIdentifiers.liveRecordingDiscard)
      Spacer()
      Button {
        model.togglePause()
      } label: {
        Label(model.isPaused ? "Resume" : "Pause", systemImage: model.isPaused ? "record.circle" : "pause.fill")
          .frame(minWidth: 74)
      }
      .help(model.isPaused ? "Resume recording" : "Pause recording and transcription")
      .accessibilityIdentifier(UITestIdentifiers.liveRecordingPause)
      Button {
        model.stopRecording()
      } label: {
        Label("Stop", systemImage: "stop.fill")
      }
      .keyboardShortcut(.defaultAction)
      .accessibilityIdentifier(UITestIdentifiers.liveRecordingStop)
    }
    .confirmationDialog("Discard this recording?", isPresented: $isConfirmingDiscard) {
      Button("Discard", role: .destructive) { model.discardRecording() }
    } message: {
      Text("You’ll lose the recording and its transcript. You can’t undo this.")
    }
  }
}
