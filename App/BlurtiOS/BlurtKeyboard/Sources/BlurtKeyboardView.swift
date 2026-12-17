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

  @State private var previousPage: Keyboard.KeyboardType?
  @State private var showingMenu = false

  var body: some View {
    let working = model.voiceState.isWorking
    VStack(spacing: 0) {
      if showingMenu, !working {
        KeyboardMenu(model: model, scheme: context.colorScheme) { showingMenu = false }
          .frame(height: keyHeight + DesignTokens.Metrics.voicebarHeight)
      } else {
        BlurtToolbar(model: model, actionHandler: services.actionHandler)
        if working {
          ListeningView(model: model, scheme: context.colorScheme)
            .frame(height: keyHeight)
        } else {
          keys
        }
      }
    }
    .overlay(alignment: .topLeading) {
      if !showingMenu, !working, model.termDraft == nil {
        KeyboardMenuButton(scheme: context.colorScheme, closing: false) { showingMenu = true }
      }
    }
    .onChange(of: model.termDraft != nil) { _, editing in
      if editing {
        previousPage = context.keyboardType
        context.keyboardType = .alphabetic
      } else if let previousPage {
        context.keyboardType = previousPage
        self.previousPage = nil
      }
    }
    .onChange(of: working) { _, active in
      if active { showingMenu = false }
    }
    .onDisappear { showingMenu = false }
  }

  private var keyHeight: CGFloat {
    let configuration = KeyboardLayoutConfiguration.blurt
    let rows = KeyboardLayout.blurt(for: context).itemRows.count
    return CGFloat(rows) * configuration.rowHeight + configuration.edgeInsets.top + configuration.edgeInsets.bottom
  }

  private var keys: some View {
    KeyboardView(
      layout: .blurt(for: context),
      services: services,
      buttonContent: { params in
        if params.item.action == .space {
          Text(" ").accessibilityLabel("Space")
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
        } else {
          params.view
        }
      },
      collapsedView: { $0.view },
      emojiKeyboard: { $0.view },
      toolbar: { _ in EmptyView() }
    )
    .keyboardToolbarStyle(Keyboard.ToolbarStyle(height: 0))
    .keyboardViewStyle(KeyboardViewStyle(edgeInsets: KeyboardLayoutConfiguration.blurt.edgeInsets))
    .keyboardButtonStyle { params in
      var style = params.standardStyle()
      style.cornerRadius = DesignTokens.Metrics.keyRadius
      if !params.isPressed {
        switch params.action {
        case .backspace, .keyboardType, .shift(.lowercased), .primary(.return), .primary(.newLine):
          style.backgroundColor = BlurtTint.modifier()

        default:
          break
        }
      }
      return style
    }
  }
}
