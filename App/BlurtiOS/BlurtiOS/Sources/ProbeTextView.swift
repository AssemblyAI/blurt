#if DEBUG
  import SwiftUI
  import UIKit

  /// A UIKit text view for multiline probe scenarios (Return key, paragraphs, sentence boundaries).
  struct ProbeTextView: UIViewRepresentable {
    let dark: Bool
    let text: String
    let sentences: Bool

    func makeUIView(context _: Context) -> UITextView {
      let view = UITextView()
      view.accessibilityIdentifier = "probe-field"
      view.text = text
      view.keyboardAppearance = dark ? .dark : .light
      view.autocorrectionType = .yes
      view.autocapitalizationType = sentences ? .sentences : .none
      view.font = .preferredFont(forTextStyle: .body)
      view.layer.borderColor = UIColor.separator.cgColor
      view.layer.borderWidth = 1
      DispatchQueue.main.async { view.becomeFirstResponder() }
      return view
    }

    func updateUIView(_: UITextView, context _: Context) {
      // Traits are fixed for the life of each probe field.
    }
  }
#endif
