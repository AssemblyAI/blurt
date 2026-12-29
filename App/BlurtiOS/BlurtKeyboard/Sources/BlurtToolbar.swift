import BlurtDesign
import BlurtiOSCore
import SwiftUI

/// The mic stays at the trailing edge when Cancel replaces the menu
/// and the suggestions give way to dictation.
struct BlurtToolbar: View {
  let model: BlurtiOSCore.KeyboardModel
  let state: KeyboardState
  let engine: BlurtKeyboardEngine
  let scheme: ColorScheme

  var body: some View {
    let voice = model.voiceState
    HStack(spacing: model.suggestions.isTyping && !voice.isWorking ? 0 : DesignTokens.Metrics.keyGap) {
      if voice.isWorking {
        GlyphKey(
          symbol: "xmark", tint: BlurtTint.legend(scheme), label: "Cancel dictation", fill: BlurtTint.field(scheme)
        ) {
          model.cancel()
        }
      } else {
        // Reserve the visible cap. The full target sits over the
        // keyboard so touches in the surrounding space also land.
        Color.clear.frame(width: DesignTokens.Metrics.glyphHit)
      }
      feedback(voice: voice)
        .frame(maxWidth: .infinity)
      // Reserve the visible cap. The full mic target sits over the
      // toolbar so touches in the surrounding margins also land.
      Color.clear.frame(width: DesignTokens.Metrics.glyphHit)
    }
    .padding(.horizontal, DesignTokens.Metrics.styleChipPad)
    .frame(maxWidth: .infinity)
    .frame(height: DesignTokens.Metrics.voicebarHeight)
  }

  @ViewBuilder
  private func feedback(voice: VoiceState) -> some View {
    if voice.isWorking {
      if model.recordingPreview.isEmpty {
        Spacer(minLength: 0)
      } else {
        previewStatus(voice)
      }
    } else if model.suggestions.isTyping {
      if state.page == .alphabetic, model.suggestions.showsSlots {
        SpellingBar(
          model: model,
          scheme: scheme,
          capsLocked: state.keyboardCase == .capsLocked
        ) { engine.chooseSuggestion($0, capsLocked: state.keyboardCase == .capsLocked) }
      } else {
        Spacer(minLength: 0)
      }
    } else if let line = model.statusLine {
      if !voice.isReady {
        if model.hasFullAccess, let url = BlurtShared.settingsURL {
          Link(destination: url) {
            toolbarMessage(line)
          }
          .buttonStyle(KeyPressStyle())
          .background(BlurtTint.field(scheme), in: Capsule())
          .accessibilityIdentifier("blurt-line")
          .accessibilityHint("Opens Blurt.")
        } else {
          Text(line)
            .font(.subheadline)
            .foregroundStyle(BlurtTint.legend(scheme))
            .multilineTextAlignment(.center)
            .lineLimit(2)
            .minimumScaleFactor(0.8)
        }
      } else {
        Button {
          model.tapMic()
        } label: {
          toolbarMessage(line)
        }
        .buttonStyle(KeyPressStyle())
        .background(BlurtTint.field(scheme), in: Capsule())
        .accessibilityIdentifier("blurt-line")
      }
    } else if model.canUndoDictation {
      undoButton()
        .frame(maxWidth: .infinity, alignment: .leading)
    } else {
      Spacer(minLength: 0)
    }
  }

  private func toolbarMessage(_ line: String) -> some View {
    Text(line)
      .font(.system(size: DesignTokens.Typography.sizeStyle))
      .foregroundStyle(BlurtTint.legend(scheme))
      .padding(.horizontal, DesignTokens.Metrics.keyGap)
      .minimumScaleFactor(0.75)
      .lineLimit(2)
      .frame(maxWidth: .infinity, maxHeight: .infinity)
      .contentShape(Rectangle())
  }

  private func previewStatus(_ voice: VoiceState) -> some View {
    VStack(spacing: 0) {
      DictationMeter(model: model, scheme: scheme, compact: true)
      HStack(spacing: DesignTokens.Metrics.keyGap) {
        Text(voice.isRecording ? "Listening" : voice.activity ?? "")
          .fontWeight(.semibold)
        if voice.isRecording, let start = model.recordingSince {
          Text(start, style: .timer)
            .monospacedDigit()
            .fixedSize()
            .foregroundStyle(.secondary)
        }
      }
    }
    .font(.subheadline)
    .foregroundStyle(BlurtTint.legend(scheme))
    .lineLimit(1)
    .minimumScaleFactor(0.6)
    .dynamicTypeSize(...DynamicTypeSize.xxxLarge)
    .accessibilityElement(children: .combine)
  }

  private func undoButton() -> some View {
    Button(action: model.undoDictation) {
      ViewThatFits(in: .horizontal) {
        HStack(spacing: DesignTokens.Metrics.keyGap) {
          Image(systemName: "arrow.uturn.backward").accessibilityHidden(true)
          Text("Undo")
        }
        .padding(.horizontal, DesignTokens.Metrics.termPad)
        .fixedSize()
        Image(systemName: "arrow.uturn.backward").accessibilityHidden(true)
          .frame(width: DesignTokens.Metrics.glyphHit)
      }
      .font(.body.weight(.medium))
      .dynamicTypeSize(...DynamicTypeSize.xxxLarge)
      .foregroundStyle(BlurtTint.legend(scheme))
      .frame(height: DesignTokens.Metrics.voicebarHeight)
      .background(BlurtTint.field(scheme), in: Capsule())
      .keyboardHitArea()
    }
    .buttonStyle(KeyPressStyle())
    .accessibilityLabel("Undo last dictation")
    .accessibilityIdentifier("blurt-undo")
  }
}
