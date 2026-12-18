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
    VStack(spacing: 0) {
      if isPad, !working {
        DigitPad(decimal: field.type == .decimalPad, handler: services.actionHandler, scheme: context.colorScheme)
      } else if field.showingMenu, !working {
        KeyboardMenu(model: model, scheme: context.colorScheme) { field.showingMenu = false }
          .frame(height: keyHeight + DesignTokens.Metrics.voicebarHeight)
      } else {
        BlurtToolbar(model: model, actionHandler: services.actionHandler)
        if working {
          ListeningView(model: model, scheme: context.colorScheme)
            .frame(height: keyHeight)
        } else if field.showingEmoji {
          EmojiPalette(handler: services.actionHandler, scheme: context.colorScheme) { field.showingEmoji = false }
            .frame(height: keyHeight)
        } else {
          keys
        }
      }
    }
    .overlay(alignment: .topLeading) {
      if !isPad, !field.showingMenu, !working {
        KeyboardMenuButton(scheme: context.colorScheme, control: .menu, compact: model.suggestions.isTyping) {
          field.showingMenu = true
        }
      }
    }
    // Hosts with an input accessory can omit the system's top margin.
    // Inset the whole keyboard, including overlays, without moving the keys.
    .padding(.top, DesignTokens.Metrics.marginVertical)
    .onChange(of: working) { _, active in
      if active {
        field.showingMenu = false
        field.showingEmoji = false
      }
    }
    .onDisappear {
      field.showingMenu = false
      field.showingEmoji = false
    }
  }

  private var isPad: Bool {
    KeyboardLayout.openingPage(for: field.type) == .numberPad
  }

  private var keyHeight: CGFloat {
    let configuration = KeyboardLayoutConfiguration.blurt
    let rows = KeyboardLayout.blurt(for: context).itemRows.count
    return CGFloat(rows) * configuration.rowHeight + configuration.edgeInsets.top + configuration.edgeInsets.bottom
  }

  private var keys: some View {
    KeyboardView(
      layout: .blurt(for: context, field: field.type),
      services: services,
      buttonContent: { params in
        if params.item.action == .space {
          Text(" ").accessibilityLabel("Space")
        } else if params.item.action == .blurtEmoji {
          Image(systemName: "face.smiling").font(.title3).accessibilityLabel("Emoji")
        } else if #available(iOS 26, *), let icon = Self.returnIcon(params.item.action) {
          Image(systemName: icon.symbol).font(.title3).accessibilityLabel(icon.label)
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
      style.cornerRadius = KeyboardLayoutConfiguration.blurt.buttonCornerRadius
      if #available(iOS 26, *), params.action == .primary(.next), !params.isPressed {
        style.backgroundColor = BlurtTint.field(context.colorScheme)
        style.foregroundColor = BlurtTint.legend(context.colorScheme)
      }
      return style
    }
    .keyboardToolbarStyle(Keyboard.ToolbarStyle(height: 0))
    .keyboardViewStyle(KeyboardViewStyle(edgeInsets: KeyboardLayoutConfiguration.blurt.edgeInsets))
  }

  private static func returnIcon(_ action: KeyboardAction) -> (symbol: String, label: String)? {
    switch action {
    case .primary(.next):
      ("chevron.right", "Next")

    case .primary(.search):
      ("arrow.right", "Search")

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
}
