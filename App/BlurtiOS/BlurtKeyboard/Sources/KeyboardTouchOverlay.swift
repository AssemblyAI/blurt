import BlurtiOSCore
import SwiftUI
import UIKit

/// Transparent UIKit multi-touch overlay sized directly to `BlurtKeyRows` so
/// touch points are always in exact row-grid coordinates (never offset by the
/// hosting controller's toolbar) while passing Globe touches through to
/// `NextKeyboardOverlay`.
struct KeyboardTouchOverlay: UIViewRepresentable {
  let layout: KeyboardLayoutSpec
  let onEvent: (KeyboardGridTouchRecognizer.Event) -> Void

  func makeUIView(context _: Context) -> KeyboardTouchView {
    let view = KeyboardTouchView()
    view.layout = layout
    view.onEvent = onEvent
    return view
  }

  func updateUIView(_ uiView: KeyboardTouchView, context _: Context) {
    uiView.layout = layout
    uiView.onEvent = onEvent
  }
}
