import BlurtDesign
import BlurtiOSCore
import UIKit

/// Backing view for `KeyboardTouchOverlay`, hosting `KeyboardGridTouchRecognizer`
/// directly in `BlurtKeyRows`'s local coordinate space.
final class KeyboardTouchView: UIView {
  var layout: KeyboardLayoutSpec?
  var onEvent: ((KeyboardGridTouchRecognizer.Event) -> Void)? {
    didSet { recognizer.onEvent = onEvent }
  }

  private let recognizer = KeyboardGridTouchRecognizer()

  override init(frame: CGRect) {
    super.init(frame: frame)
    isOpaque = false
    isMultipleTouchEnabled = true
    accessibilityElementsHidden = true
    backgroundColor = UIColor.white.withAlphaComponent(DesignTokens.Metrics.opacityHitArea)
    addGestureRecognizer(recognizer)
  }

  @available(*, unavailable)
  required init?(coder _: NSCoder) {
    fatalError("init(coder:) has not been implemented")
  }

  override func hitTest(_ point: CGPoint, with _: UIEvent?) -> UIView? {
    guard bounds.contains(point), let layout else {
      return nil
    }
    guard let target = KeyboardHitTest.target(at: point, in: layout, size: bounds.size) else {
      return nil
    }
    return target.item.action == .nextKeyboard ? nil : self
  }
}
