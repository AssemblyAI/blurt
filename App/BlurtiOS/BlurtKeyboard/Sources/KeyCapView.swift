import BlurtDesign
import BlurtiOSCore
import SwiftUI

/// Renders a single Apple-accurate key cap with touch handling, press preview callouts,
/// long-press diacritic selection, iPad downward flicks, and spacebar cursor dragging.
struct KeyCapView: View {
  let item: KeyItem
  let rowWidth: CGFloat
  let metrics: KeyboardLayoutMetrics
  let device: KeyboardDevice
  let keyboardCase: KeyboardCase
  let scheme: ColorScheme
  let engine: BlurtKeyboardEngine

  @Environment(\.accessibilityReduceMotion)
  private var reduceMotion
  @State private var press: KeyPressOrder.Press?
  @State private var menu: KeyboardDiacritics.Menu?
  @State private var selectedDiacriticIndex = 0
  @State private var flickedSecondary = false
  @State private var longPressTask: Task<Void, Never>?
  @State private var lastDragX: CGFloat = 0

  var isPad: Bool {
    device == .pad || device == .padPro
  }

  private var isPressed: Bool { press != nil }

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
    guard !metrics.isGlass || isPad else {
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
    GeometryReader { proxy in
      keyFace
        .overlay(alignment: .bottom) {
          let offset = -(proxy.size.height - metrics.rowGap / 2)
          if let menu {
            diacriticCallout(menu: menu, selectedIndex: selectedDiacriticIndex)
              .offset(x: menu.offset, y: offset - DesignTokens.Metrics.styleChipGap)
          } else if !isPad, case .character(let text) = item.action {
            characterPreview(text, proxy: proxy)
          }
        }
        .overlay {
          if item.action == .nextKeyboard {
            NextKeyboardOverlay(controller: engine.controller)
          }
        }
        .gesture(keyGesture(proxy))
        .disabled(isReturnDisabled)
        .onDisappear {
          cancelTimers()
          if let press { engine.cancel(press) }
          resetVisualState()
        }
    }
    .zIndex(isPressed || menu != nil ? 10 : 0)
  }

  private var keyFace: some View {
    let capInsetX = metrics.keyGap / 2
    let capInsetY = metrics.rowGap / 2
    // Classic reports a 46 pt accessibility frame on a 54 pt pitch.
    // Keep the whole cell tappable, including the gap outside that frame.
    let height = metrics.isGlass || isPad ? metrics.rowHeight : metrics.capHeight + 4
    return capBody(pressed: isPressed, flicked: flickedSecondary)
      .frame(maxWidth: .infinity, maxHeight: .infinity)
      .background {
        RoundedRectangle(cornerRadius: metrics.cornerRadius, style: .continuous)
          .fill(capFill)
          .shadow(color: BlurtTint.keyShadow(scheme), radius: 0, x: 0, y: 1)
          .keyboardHighlight(pressed: isPressed, reduceMotion: reduceMotion)
      }
      .padding(.horizontal, capInsetX)
      .padding(.vertical, capInsetY)
      .keyboardHitArea(BlurtTint.field(scheme))
      .contentShape(.accessibility, Rectangle().scale(y: height / metrics.rowHeight))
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
  private func characterPreview(_ text: String, proxy: GeometryProxy) -> some View {
    ZStack(alignment: .bottom) {
      Color.clear
      if isPressed {
        let center = proxy.frame(in: .named("keyboard-row")).midX
        unsafe pressCallout(text: text, center: center, cellWidth: proxy.size.width)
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

  private func keyGesture(_ proxy: GeometryProxy) -> some Gesture {
    DragGesture(minimumDistance: 0)
      .onChanged { value in handleDragChanged(value, proxy: proxy) }
      .onEnded { value in handleDragEnded(value, cellWidth: proxy.size.width) }
  }

  private func handleDragChanged(_ value: DragGesture.Value, proxy: GeometryProxy) {
    guard let press else {
      lastDragX = value.location.x
      flickedSecondary = false
      let began = engine.press(item.action)
      self.press = began
      scheduleLongPress(began, proxy: proxy)
      return
    }
    if item.action == .space, engine.state.isSpacebarDragging {
      let delta = value.location.x - lastDragX
      lastDragX = value.location.x
      engine.updateSpacebarDrag(deltaX: delta)
      return
    }
    if let menu {
      select(menu.selection(at: value.translation.width), in: menu, for: press)
      return
    }
    if isPad, let secondary = item.secondary {
      flickedSecondary = value.translation.height > 18
      engine.choose(flickedSecondary ? .init(text: secondary, isExact: false) : nil, for: press)
    }
  }

  private func handleDragEnded(_ value: DragGesture.Value, cellWidth: CGFloat) {
    cancelTimers()
    defer { resetVisualState() }
    if engine.state.isSpacebarDragging {
      engine.endSpacebarDrag()
      return
    }
    guard let press else {
      return
    }
    if let menu { select(menu.selection(at: value.translation.width), in: menu, for: press) }
    let slidAway = abs(value.translation.width) > max(cellWidth * 1.5, 80) || abs(value.translation.height) > 80
    if slidAway, menu == nil, !flickedSecondary {
      engine.cancel(press)
    } else {
      engine.release(press)
    }
  }

  private func select(_ index: Int, in menu: KeyboardDiacritics.Menu, for press: KeyPressOrder.Press) {
    selectedDiacriticIndex = index
    engine.choose(.init(text: menu.choices[index], isExact: true), for: press)
  }

  private func scheduleLongPress(_ press: KeyPressOrder.Press, proxy: GeometryProxy) {
    cancelTimers()
    if item.action == .space {
      let delay = UInt64(DesignTokens.Motion.spaceHold * 1_000_000_000)
      longPressTask = Task {
        try? await Task.sleep(nanoseconds: delay)
        guard !Task.isCancelled, isPressed, engine.canHold(press) else {
          return
        }
        engine.beginSpacebarDrag()
      }
      return
    }
    let choices = KeyboardDiacritics.alternatives(for: item.action, uppercased: keyboardCase.isUppercased)
    guard !choices.isEmpty else {
      return
    }
    let inset = DesignTokens.Metrics.styleChipGap
    let center = proxy.frame(in: .named("keyboard-row")).midX - inset
    longPressTask = Task {
      try? await Task.sleep(nanoseconds: 380_000_000)
      guard !Task.isCancelled, isPressed, engine.canHold(press),
        let opened = KeyboardDiacritics.Menu(choices: choices, center: center, availableWidth: rowWidth - inset * 2)
      else {
        return
      }
      menu = opened
      select(opened.selection(at: 0), in: opened, for: press)
    }
  }

  private func cancelTimers() {
    longPressTask?.cancel()
    longPressTask = nil
  }

  private func resetVisualState() {
    press = nil
    menu = nil
    selectedDiacriticIndex = 0
    flickedSecondary = false
  }
}
