import BlurtDesign
import BlurtiOSCore
import SwiftUI

/// Renders a single Apple-accurate key cap with touch handling, press preview callouts,
/// long-press diacritic selection, iPad downward flicks, and spacebar cursor dragging.
struct KeyCapView: View {
  let item: KeyItem
  let metrics: KeyboardLayoutMetrics
  let device: KeyboardDevice
  let keyboardCase: KeyboardCase
  let scheme: ColorScheme
  let engine: BlurtKeyboardEngine

  @State private var isPressed = false
  @State private var diacritics: [String] = []
  @State private var selectedDiacriticIndex = 0
  @State private var flickedSecondary = false
  @State private var longPressTask: Task<Void, Never>?
  @State private var lastDragX: CGFloat = 0

  var isPad: Bool {
    device == .pad || device == .padPro
  }

  var capForeground: Color {
    if isAccentedReturn {
      return BlurtTint.accentedReturnLegend
    }
    if isShiftActive, !isPressed {
      return BlurtTint.activeShiftLegend
    }
    return BlurtTint.legend(scheme)
  }

  private var showsPressCallout: Bool {
    guard isPressed, !isPad, diacritics.isEmpty else {
      return false
    }
    if case .character = item.action {
      return true
    }
    return false
  }

  private var isShiftActive: Bool {
    (item.action == .shift && keyboardCase.isUppercased)
      || (item.action == .capsLock && keyboardCase == .capsLocked)
  }

  private var isAccentedReturn: Bool {
    if case .primary(let key) = item.action {
      return key.isAccented
    }
    return false
  }

  private var capFill: Color {
    if isAccentedReturn {
      return isPressed
        ? BlurtTint.accentedReturnFill.opacity(0.8)  // literal-ok: Apple system blue pressed state
        : BlurtTint.accentedReturnFill
    }
    if isShiftActive, !isPressed {
      return BlurtTint.activeShiftFill
    }
    if isPressed {
      return BlurtTint.pressed(scheme, isModifier: item.isModifier)
    }
    return item.isModifier ? BlurtTint.modifier(scheme) : BlurtTint.field(scheme)
  }

  var body: some View {
    GeometryReader { proxy in
      let capInsetX = metrics.keyGap / 2
      let capInsetY = metrics.rowGap / 2
      let calloutOffset = -(proxy.size.height - capInsetY)
      let diacriticOffset = calloutOffset - DesignTokens.Metrics.styleChipGap
      capBody(pressed: isPressed, flicked: flickedSecondary)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(capFill, in: RoundedRectangle(cornerRadius: metrics.cornerRadius, style: .continuous))
        .shadow(color: BlurtTint.keyShadow(scheme), radius: 0, x: 0, y: 1)
        .padding(.horizontal, capInsetX)
        .padding(.vertical, capInsetY)
        .keyboardHitArea(BlurtTint.field(scheme))
        .overlay(alignment: .bottom) {
          if showsPressCallout, case .character(let text) = item.action {
            pressCallout(text: text, width: proxy.size.width)
              .offset(y: calloutOffset)
          } else if !diacritics.isEmpty {
            diacriticCallout(choices: diacritics, selectedIndex: selectedDiacriticIndex)
              .offset(y: diacriticOffset)
          }
        }
        .overlay {
          if item.action == .nextKeyboard {
            NextKeyboardOverlay(controller: engine.controller)
          }
        }
        .gesture(keyGesture(cellWidth: proxy.size.width))
        .onDisappear { cancelTimers() }
    }
    .zIndex(isPressed || !diacritics.isEmpty ? 10 : 0)
    .accessibilityElement(children: .ignore)
    .accessibilityLabel(item.accessibilityLabel)
    .accessibilityIdentifier(item.accessibilityIdentifier ?? "")
    .accessibilityAction {
      engine.press(item.action)
      engine.release(item.action)
    }
    .accessibilityAddTraits(.isKeyboardKey)
    .accessibilityRemoveTraits(.isButton)
  }

  private func keyGesture(cellWidth: CGFloat) -> some Gesture {
    DragGesture(minimumDistance: 0)
      .onChanged { value in handleDragChanged(value, cellWidth: cellWidth) }
      .onEnded { value in handleDragEnded(value, cellWidth: cellWidth) }
  }

  private func handleDragChanged(_ value: DragGesture.Value, cellWidth: CGFloat) {
    if !isPressed {
      isPressed = true
      lastDragX = value.location.x
      flickedSecondary = false
      engine.press(item.action)
      scheduleLongPress()
    }
    if item.action == .space, engine.state.isSpacebarDragging {
      let delta = value.location.x - lastDragX
      lastDragX = value.location.x
      engine.updateSpacebarDrag(deltaX: delta)
      return
    }
    if !diacritics.isEmpty {
      let step = max(34, cellWidth)
      let offset = Int((value.translation.width / step).rounded())
      selectedDiacriticIndex = min(max(0, offset), diacritics.count - 1)
      return
    }
    if isPad, item.secondary != nil {
      flickedSecondary = value.translation.height > 18
    }
  }

  private func handleDragEnded(_ value: DragGesture.Value, cellWidth: CGFloat) {
    cancelTimers()
    if engine.state.isSpacebarDragging {
      engine.endSpacebarDrag()
      resetVisualState()
      return
    }
    if !diacritics.isEmpty {
      let chosen = diacritics[min(selectedDiacriticIndex, diacritics.count - 1)]
      resetVisualState()
      engine.release(item.action, overrideText: chosen)
      return
    }
    if isPad, let secondary = item.secondary, flickedSecondary {
      resetVisualState()
      engine.release(item.action, overrideText: secondary)
      return
    }
    let cancelled = abs(value.translation.width) > max(cellWidth * 1.5, 80) || abs(value.translation.height) > 80
    resetVisualState()
    if cancelled {
      engine.cancel(item.action)
    } else {
      engine.release(item.action)
    }
  }

  private func scheduleLongPress() {
    cancelTimers()
    if item.action == .space {
      let delay = UInt64(DesignTokens.Motion.spaceHold * 1_000_000_000)
      longPressTask = Task {
        try? await Task.sleep(nanoseconds: delay)
        guard !Task.isCancelled, isPressed else {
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
    longPressTask = Task {
      try? await Task.sleep(nanoseconds: 380_000_000)
      guard !Task.isCancelled, isPressed else {
        return
      }
      diacritics = choices
      selectedDiacriticIndex = 0
    }
  }

  private func cancelTimers() {
    longPressTask?.cancel()
    longPressTask = nil
  }

  private func resetVisualState() {
    isPressed = false
    diacritics = []
    selectedDiacriticIndex = 0
    flickedSecondary = false
  }
}
