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

  @State private var showingMenu = false

  var body: some View {
    let working = model.voiceState.isWorking
    let layout = KeyboardLayout.blurt(for: context)
    let edges = layout.configuration.edgeInsets
    let keyHeight = layout.itemRows.totalHeight + edges.top + edges.bottom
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
          keys(layout)
        }
      }
    }
    .overlay(alignment: .topLeading) {
      if !showingMenu, !working {
        KeyboardMenuButton(scheme: context.colorScheme, control: .menu) { showingMenu = true }
      }
    }
    // Hosts with an input accessory can omit the system's top margin.
    // Inset the whole keyboard, including overlays, without moving the keys.
    .padding(.top, DesignTokens.Metrics.marginVertical)
    .onChange(of: working) { _, active in
      if active { showingMenu = false }
    }
    .onDisappear { showingMenu = false }
  }

  private func keys(_ layout: KeyboardLayout) -> some View {
    let configuration = layout.configuration
    return KeyboardView(
      layout: layout,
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
    // The standard glass style supplies its own radius independently of the layout.
    .keyboardButtonStyle { params in
      var style = params.standardStyle()
      style.cornerRadius = configuration.buttonCornerRadius
      return style
    }
    .keyboardToolbarStyle(Keyboard.ToolbarStyle(height: 0))
    .keyboardViewStyle(KeyboardViewStyle(edgeInsets: configuration.edgeInsets))
  }
}
