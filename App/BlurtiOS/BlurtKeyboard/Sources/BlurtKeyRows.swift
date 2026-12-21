import BlurtDesign
import BlurtiOSCore
import KeyboardKit
import SwiftUI

/// Keep the key grid independent of the changing toolbar and status. A new
/// case, field or page still supplies a new layout from the observed context.
nonisolated struct BlurtKeyRows: View, Equatable {
  let layout: KeyboardLayout
  let services: KeyboardServices
  let scheme: ColorScheme

  var body: some View {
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
        if params.item.action == .backspace {
          params.view.keyboardGestureConfiguration(GestureButtonConfiguration(repeatDelay: BackspaceRepeat.delay))
        } else if params.item.action == .space {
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
        style.backgroundColor = BlurtTint.field(scheme)
        style.foregroundColor = BlurtTint.legend(scheme)
      }
      return style
    }
    .keyboardToolbarStyle(Keyboard.ToolbarStyle(height: 0))
    .keyboardViewStyle(KeyboardViewStyle(edgeInsets: configuration.edgeInsets))
  }

  static func == (lhs: Self, rhs: Self) -> Bool {
    let a = lhs.layout
    let b = rhs.layout
    return lhs.services === rhs.services && lhs.scheme == rhs.scheme && a.configuration == b.configuration
      && a.idealItemHeight == b.idealItemHeight && a.idealItemInsets == b.idealItemInsets
      && a.inputToolbarInputSet == b.inputToolbarInputSet && a.itemRows == b.itemRows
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
}
