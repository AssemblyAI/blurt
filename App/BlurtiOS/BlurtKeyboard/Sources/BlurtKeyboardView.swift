import BlurtDesign
import BlurtiOSCore
import KeyboardKit
import SwiftUI

/// Keep the same footprint in every mode. Removing the actual key views
/// prevents KeyboardKit from exposing hidden keys to assistive technology.
struct BlurtKeyboardView: View {
  var services: KeyboardServices
  /// Observed, so the layout is rebuilt as KeyboardKit changes the case,
  /// the page or the locale: a layout handed over once kept the uppercase
  /// letters the keyboard came up with, and typed them.
  @ObservedObject var context: KeyboardContext
  var model: BlurtiOSCore.KeyboardModel

  let field: KeyboardField

  var body: some View {
    let working = model.voiceState.isWorking
    let layout = KeyboardLayout.blurt(for: context, field: field.type)
    let edges = layout.configuration.edgeInsets
    let keyHeight = layout.itemRows.totalHeight + edges.top + edges.bottom
    VStack(spacing: 0) {
      if showsDigitPad, !working {
        DigitPad(
          decimal: field.type == .decimalPad,
          handler: services.actionHandler,
          scheme: context.colorScheme,
          configuration: layout.configuration
        )
      } else if field.showingMenu, !working {
        KeyboardMenu(model: model, scheme: context.colorScheme) { field.showingMenu = false }
          .frame(height: keyHeight + DesignTokens.Metrics.voicebarHeight)
      } else {
        BlurtToolbar(model: model, actionHandler: services.actionHandler)
        if working {
          ListeningView(model: model, scheme: context.colorScheme)
            .frame(height: keyHeight)
        } else if let category = field.emojiCategory {
          // The outgoing grid can still render after a return to letters.
          // Give it the current value, never a binding that can become nil.
          EmojiPalette(handler: services.actionHandler, scheme: context.colorScheme, category: category) { selection in
            field.emojiCategory = selection
          }
          .frame(height: keyHeight)
        } else {
          BlurtKeyRows(layout: layout, services: services, scheme: context.colorScheme).equatable()
        }
      }
    }
    .overlay(alignment: .topLeading) {
      if !showsDigitPad, !field.showingMenu, !working {
        KeyboardMenuButton(scheme: context.colorScheme, control: .menu, compact: model.suggestions.isTyping) {
          field.showingMenu = true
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

        case .idle, .copied, .pasted, .error:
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
    }
  }

  private var showsDigitPad: Bool {
    KeyboardLayout.openingPage(for: field.type) == .numberPad
  }
}
