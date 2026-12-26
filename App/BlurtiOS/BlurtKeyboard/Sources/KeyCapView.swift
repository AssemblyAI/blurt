import BlurtDesign
import BlurtiOSCore
import SwiftUI

/// Renders a single Apple-accurate key cap with press preview callouts,
/// long-press diacritic display, and iPad downward flick visual state.
struct KeyCapView: View {
  let item: KeyItem
  let slot: KeyboardHitTest.KeySlot
  let touchState: KeyboardTouchState
  let cellWidth: CGFloat
  let cellHeight: CGFloat
  let centerX: CGFloat
  let rowWidth: CGFloat
  let metrics: KeyboardLayoutMetrics
  let device: KeyboardDevice
  let keyboardCase: KeyboardCase
  let scheme: ColorScheme
  let engine: BlurtKeyboardEngine

  @Environment(\.accessibilityReduceMotion)
  private var reduceMotion

  var isPad: Bool {
    device == .pad || device == .padPro
  }

  private var isPressed: Bool { touchState.pressedSlots.contains(slot) }
  private var activeMenu: KeyboardTouchState.ActiveMenu? {
    guard let active = touchState.activeMenu, active.slot == slot else {
      return nil
    }
    return active
  }

  private var flickedSecondary: Bool { touchState.flickedSlots.contains(slot) }

  var capForeground: Color {
    if isReturnDisabled {
      return BlurtTint.disabledReturnLegend(scheme)
    }
    if isAccentedReturn {
      return BlurtTint.accentedReturnLegend
    }
    if isShiftActive, !isPressed {
      return BlurtTint.activeShiftLegend
    }
    return BlurtTint.legend(scheme)
  }

  private var isShiftActive: Bool {
    guard isPad else {
      return false
    }
    return (item.action == .shift && keyboardCase.isUppercased)
      || (item.action == .capsLock && keyboardCase == .capsLocked)
  }

  private var isReturnDisabled: Bool {
    guard case .primary = item.action else {
      return false
    }
    return !engine.model.isReturnKeyEnabled
  }

  private var isAccentedReturn: Bool {
    if case .primary(let key) = item.action {
      return key.isAccented
    }
    return false
  }

  private var capFill: Color {
    if isReturnDisabled {
      return BlurtTint.disabledReturnFill(scheme)
    }
    if isAccentedReturn {
      return isPressed
        ? BlurtTint.accentedReturnFill.opacity(0.8)  // literal-ok: Apple system blue pressed state
        : BlurtTint.accentedReturnFill
    }
    if isShiftActive, !isPressed {
      return BlurtTint.activeShiftFill(scheme)
    }
    if isPressed {
      return BlurtTint.pressed(scheme, isModifier: item.isModifier)
    }
    return item.isModifier ? BlurtTint.modifier(scheme) : BlurtTint.field(scheme)
  }

  var body: some View {
    keyFace
      .overlay(alignment: .bottom) {
        let offset = -(cellHeight - metrics.rowGap / 2)
        if let activeMenu {
          diacriticCallout(menu: activeMenu.menu, selectedIndex: activeMenu.selectedIndex)
            .offset(x: activeMenu.menu.offset, y: offset - DesignTokens.Metrics.styleChipGap)
        } else if !isPad, case .character(let text) = item.action {
          characterPreview(text)
        }
      }
      .overlay {
        if item.action == .nextKeyboard {
          NextKeyboardOverlay(controller: engine.controller)
        }
      }
      .disabled(isReturnDisabled)
      .zIndex(isPressed || activeMenu != nil ? 10 : 0)
  }

  private var keyFace: some View {
    let capInsetX = metrics.keyGap / 2
    let capInsetY = metrics.rowGap / 2
    return capBody(pressed: isPressed, flicked: flickedSecondary)
      .frame(maxWidth: .infinity, maxHeight: .infinity)
      .background {
        RoundedRectangle(cornerRadius: metrics.cornerRadius, style: .continuous)
          .fill(capFill)
          .keyboardHighlight(pressed: isPressed, reduceMotion: reduceMotion)
      }
      .padding(.horizontal, capInsetX)
      .padding(.vertical, capInsetY)
      .keyboardHitArea(BlurtTint.field(scheme))
      .contentShape(.accessibility, Rectangle())
      .accessibilityElement(children: .ignore)
      .accessibilityLabel(item.accessibilityLabel)
      .accessibilityIdentifier(item.accessibilityIdentifier ?? "")
      .accessibilityAction {
        engine.tap(item.action)
      }
      .accessibilityAddTraits(.isKeyboardKey)
      .accessibilityRemoveTraits(.isButton)
  }

  /// Keep the transition inside the overlay. In particular, a capital preview
  /// can finish disappearing while the rows have already switched to lowercase.
  private func characterPreview(_ text: String) -> some View {
    ZStack(alignment: .bottom) {
      Color.clear
      if isPressed {
        unsafe pressCallout(text: text, center: centerX, cellWidth: cellWidth)
          .transition(.asymmetric(insertion: .identity, removal: .opacity))
      }
    }
    .animation(
      isPressed || reduceMotion ? nil : .linear(duration: 0.016).delay(0.025),  // literal-ok: one-frame release
      value: isPressed
    )
    .allowsHitTesting(false)
    .accessibilityHidden(true)
  }
}
