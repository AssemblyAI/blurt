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
          keys(layout)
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

  private static func returnIcon(_ action: KeyboardAction) -> (symbol: String, label: String)? {
    switch action {
    case .primary(.next):
      ("chevron.right", "Next")

    case .primary(.search):
      ("magnifyingglass", "Search")

    case .primary(.go):
      ("arrow.right", "Go")

    case .primary(.send):
      ("arrow.up", "Send")

    case .primary(.done):
      ("checkmark", "Done")

    default:
      nil
    }
  }

  private func keys(_ layout: KeyboardLayout) -> some View {
    let configuration = layout.configuration
    return KeyboardView(
      layout: layout,
      services: services,
      buttonContent: { params in
        if params.item.action == .space {
          Text(" ").accessibilityLabel("Space")
        } else if params.item.action == .blurtEmoji {
          Image(systemName: "face.smiling")
            .font(.title3)
            .dynamicTypeSize(...DynamicTypeSize.xxxLarge)
            .accessibilityLabel("Emoji")
        } else if #available(iOS 26, *), let icon = Self.returnIcon(params.item.action) {
          Image(systemName: icon.symbol)
            .font(.title3)
            .dynamicTypeSize(...DynamicTypeSize.xxxLarge)
            .accessibilityLabel(icon.label)
        } else {
          params.view
        }
      },
      buttonView: { params in
        if params.item.action == .space {
          // The hold that moves the cursor comes sooner than KeyboardKit's
          // half second (`motion/space-hold`).
          params.view.keyboardGestureConfiguration(
            GestureButtonConfiguration(longPressDelay: DesignTokens.Motion.spaceHold)
          )
        } else if params.item.action == .blurtEmoji {
          params.view.accessibilityLabel("Emoji").accessibilityIdentifier("emoji")
        } else {
          params.view
        }
      },
      collapsedView: { $0.view },
      emojiKeyboard: { $0.view },
      toolbar: { _ in EmptyView() }
    )
    // The standard glass style supplies its own radius independently of the layout.
    .keyboardButtonStyle { params in
      var style = params.standardStyle()
      style.cornerRadius = configuration.buttonCornerRadius
      if #available(iOS 26, *), params.action == .primary(.next), !params.isPressed {
        style.backgroundColor = BlurtTint.field(context.colorScheme)
        style.foregroundColor = BlurtTint.legend(context.colorScheme)
      }
      return style
    }
    .keyboardToolbarStyle(Keyboard.ToolbarStyle(height: 0))
    .keyboardViewStyle(KeyboardViewStyle(edgeInsets: configuration.edgeInsets))
  }
}
