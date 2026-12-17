import BlurtDesign
import BlurtiOSCore
import KeyboardKit
import SwiftUI

/// The menu and Start share the system suggestion band's height. While
/// recording, Cancel replaces the menu and Stop stays under the same thumb.
struct BlurtToolbar: View {
  let model: BlurtiOSCore.KeyboardModel
  let actionHandler: any KeyboardActionHandler
  @EnvironmentObject private var keyboardContext: KeyboardContext

  var body: some View {
    let scheme = keyboardContext.colorScheme
    let state = model.voiceState
    Group {
      if model.termDraft != nil {
        TermField(model: model)
      } else {
        HStack(spacing: DesignTokens.Metrics.keyGap) {
          if state.canCancel {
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
          feedback(state: state, scheme: scheme)
            .frame(maxWidth: .infinity)
          if state.isReady || canOpenApp {
            MicKey(model: model, actionHandler: actionHandler).fixedSize()
          }
        }
        .padding(.horizontal, DesignTokens.Metrics.styleChipPad)
      }
    }
    .frame(maxWidth: .infinity)
    .frame(height: DesignTokens.Metrics.voicebarHeight)
  }

  private var canOpenApp: Bool {
    #if DEBUG
      true
    #else
      false
    #endif
  }

  @ViewBuilder
  private func feedback(state: VoiceState, scheme: ColorScheme) -> some View {
    if state.isWorking {
      Spacer(minLength: 0)
    } else if model.termListFullAt != nil {
      Text(VoiceNotice.Copy.termsFull)
        .font(.footnote.weight(.medium))
        .foregroundStyle(BlurtTint.legend(scheme))
        .multilineTextAlignment(.center)
        .lineLimit(2)
        .minimumScaleFactor(0.75)
        .onAppear { AccessibilityNotification.Announcement(VoiceNotice.Copy.termsFull).post() }
    } else if model.selectedTerm != nil, model.hasFullAccess {
      AddTermKey(model: model)
    } else if !model.suggestions.choices.isEmpty, keyboardContext.keyboardType == .alphabetic {
      SpellingBar(model: model, scheme: scheme)
    } else if let line = model.statusLine, line.text != VoiceNotice.Copy.tapToOpen {
      if !state.isReady, !canOpenApp {
        Text(line.text)
          .font(.subheadline)
          .foregroundStyle(BlurtTint.legend(scheme))
          .multilineTextAlignment(.center)
          .lineLimit(2)
          .minimumScaleFactor(0.8)
      } else {
        Button {
          model.tapMic()
        } label: {
          Text(line.text)
            .padding(.horizontal, DesignTokens.Metrics.keyGap)
            .minimumScaleFactor(0.75)
            .lineLimit(2)
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .contentShape(Rectangle())
        }
        .buttonStyle(KeyPressStyle())
        .background(BlurtTint.field(scheme), in: Capsule())
        .accessibilityIdentifier("blurt-line")
        .font(.system(size: DesignTokens.Typography.sizeStyle))
        .foregroundStyle(BlurtTint.legend(scheme))
      }
    } else {
      Spacer(minLength: 0)
    }
  }
}
