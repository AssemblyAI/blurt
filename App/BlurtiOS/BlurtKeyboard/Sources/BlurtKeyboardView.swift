import BlurtDesign
import BlurtiOSCore
import SwiftUI

/// Keep the same footprint in every mode. Removing the actual key views
/// prevents exposing hidden keys to assistive technology.
struct BlurtKeyboardView: View {
  // iOS resolves the field's appearance on the keyboard container. Inherit
  // its live scheme so switching back can't reuse the previous field's colors.
  @Environment(\.colorScheme)
  private var scheme
  let state: KeyboardState
  let engine: BlurtKeyboardEngine
  let model: BlurtiOSCore.KeyboardModel
  let field: KeyboardField

  var body: some View {
    let working = model.voiceState.isWorking
    let layout = state.layout()
    let keyHeight = layout.totalHeight
    VStack(spacing: 0) {
      if showsDigitPad, !working {
        digitPad(layout: layout)
      } else if field.showingMenu, !working {
        KeyboardMenu(model: model, state: state, scheme: scheme) { field.showingMenu = false }
          .frame(height: keyHeight + DesignTokens.Metrics.voicebarHeight)
      } else if working, model.recordingPreview.isEmpty {
        ZStack(alignment: .top) {
          ListeningView(model: model, scheme: scheme)
            .frame(height: keyHeight + DesignTokens.Metrics.voicebarHeight)
          toolbar
        }
      } else {
        toolbar
        if working {
          ListeningView(model: model, scheme: scheme)
            .frame(height: keyHeight)
        } else if let category = field.emojiCategory {
          // The outgoing grid can still render after a return to letters.
          // Give it the current value, never a binding that can become nil.
          EmojiPalette(engine: engine, scheme: scheme, category: category) { selection in
            field.emojiCategory = selection
          }
          .frame(height: keyHeight)
        } else {
          BlurtKeyRows(layout: layout, keyboardCase: state.keyboardCase, scheme: scheme, engine: engine).equatable()
        }
      }
    }
    // Hosts with an input accessory can omit the system's top margin.
    // Inset the whole keyboard, including overlays, without moving the keys.
    .padding(.top, DesignTokens.Metrics.marginVertical)
    #if DEBUG
      .onChange(of: model.voiceState.phase, initial: true) { _, phase in
        switch phase {
        case .connecting:
          DictationActivity.connecting.report()

        case .recording:
          DictationActivity.recording.report()

        case .processing:
          DictationActivity.transcribing.report()

        case .idle:
          DictationActivity.idle.report()
        }
      }
      .onDisappear { DictationActivity.idle.report() }
    #endif
    .onChange(of: working) { _, active in
      if active {
        field.showingMenu = false
        field.emojiCategory = nil
      }
    }
    .onDisappear {
      field.showingMenu = false
      field.emojiCategory = nil
      engine.resetGestures()
    }
  }

  private var toolbar: some View {
    BlurtToolbar(model: model, state: state, engine: engine, scheme: scheme)
      .overlay(alignment: .topLeading) {
        if !model.voiceState.isWorking {
          KeyboardMenuButton(scheme: scheme, control: .menu, besideSuggestions: model.suggestions.isTyping) {
            field.showingMenu = true
          }
        }
      }
      .overlay(alignment: .topTrailing) {
        MicKey(
          model: model,
          scheme: scheme,
          besideSuggestions: model.suggestions.isTyping && !model.voiceState.isWorking
        ) {
          engine.feedback.play(.input)
        }
        .offset(y: -DesignTokens.Metrics.marginVertical)
      }
  }

  private var showsDigitPad: Bool {
    KeyboardLayoutSpec.openingPage(for: field.type) == .numberPad
  }

  private func digitPad(layout: KeyboardLayoutSpec) -> some View {
    DigitPad(
      decimal: field.type == .decimalPad,
      needsGlobe: state.needsGlobe,
      showsDismiss: state.device == .pad || state.device == .padPro,
      engine: engine,
      scheme: scheme,
      metrics: layout.metrics
    )
  }
}
