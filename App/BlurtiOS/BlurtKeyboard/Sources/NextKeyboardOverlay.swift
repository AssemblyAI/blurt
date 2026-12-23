import SwiftUI
import UIKit

/// Transparent `UIButton` overlay wired to `UIInputViewController.handleInputModeList(from:with:)`
/// so tapping the in-row globe cycles keyboards and holding it opens iOS's keyboard switcher menu.
struct NextKeyboardOverlay: UIViewRepresentable {
  weak var controller: UIInputViewController?

  func makeUIView(context _: Context) -> UIButton {
    let button = UIButton(type: .custom)
    button.backgroundColor = .clear
    if let controller {
      button.addTarget(
        controller,
        action: #selector(UIInputViewController.handleInputModeList(from:with:)),
        for: .allTouchEvents
      )
    }
    return button
  }

  func updateUIView(_ uiView: UIButton, context _: Context) {
    uiView.removeTarget(nil, action: nil, for: .allTouchEvents)
    if let controller {
      uiView.addTarget(
        controller,
        action: #selector(UIInputViewController.handleInputModeList(from:with:)),
        for: .allTouchEvents
      )
    }
  }
}
