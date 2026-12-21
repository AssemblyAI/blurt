#if DEBUG
  import BlurtDesign
  import SwiftUI
  import UIKit

  /// A UIKit field, since `keyboardAppearance` and `autocorrectionType` are
  /// what decide which keyboard iOS shows: the appearance picks the face, and
  /// autocorrection brings the predictive bar up, which is the band the
  /// keyboard's voice row stands in for.
  struct ProbeField: UIViewRepresentable {
    let dark: Bool
    let text: String
    let sentences: Bool

    func makeUIView(context _: Context) -> UITextField {
      let field = UITextField()
      field.accessibilityIdentifier = "probe-field"
      field.text = text
      field.keyboardAppearance = dark ? .dark : .light
      field.autocorrectionType = .yes
      field.autocapitalizationType = sentences ? .sentences : .none
      field.borderStyle = .roundedRect
      field.placeholder = "probe"
      if CommandLine.arguments.contains("-BlurtProbeTiming") {
        // The test runner and this process share the same monotonic clock.
        // Timestamp receipt in the host, before XCTest waits for idleness.
        let timestamp = UIAction { [weak field] _ in
          field?.accessibilityLabel = String(DispatchTime.now().uptimeNanoseconds)
        }
        field.addAction(timestamp, for: .editingChanged)
      }
      if CommandLine.arguments.contains("-BlurtProbeDelete") {
        var start: UInt64?
        var log = ""
        let trace = UIAction { [weak field] _ in
          let now = DispatchTime.now().uptimeNanoseconds
          if start == nil { start = now }
          log += "\((now - (start ?? now)) / 1_000_000),\(field?.text?.count ?? 0) "
          field?.accessibilityLabel = log
        }
        field.addAction(trace, for: .editingChanged)
      }
      if CommandLine.arguments.contains("-BlurtProbeAccessory") {
        // Some hosts attach a toolbar directly to the top of the extension.
        let accessory = UILabel(frame: CGRect(x: 0, y: 0, width: 0, height: DesignTokens.Metrics.voicebarHeight))
        accessory.text = "Host toolbar"
        accessory.accessibilityIdentifier = "probe-accessory"
        field.inputAccessoryView = accessory
      }
      DispatchQueue.main.async { field.becomeFirstResponder() }
      return field
    }

    func updateUIView(_: UITextField, context _: Context) {
      // Nothing to update: the probe's field is configured once, at launch, and never re-rendered.
    }
  }
#endif
