#if DEBUG
  import SwiftUI
  import UIKit

  /// Switch between fields without dismissing the extension, as in a form.
  struct ProbeTraits: View {
    private struct Field: UIViewRepresentable {
      let label: String
      var type: UIKeyboardType = .default
      var enter: UIReturnKeyType = .default
      var automaticReturn = false
      var caps: UITextAutocapitalizationType = .none
      var secure = false
      var appearance: UIKeyboardAppearance = .light

      func makeUIView(context _: Context) -> UITextField {
        let field = UITextField()
        field.placeholder = label
        field.accessibilityIdentifier = label
        field.keyboardType = type
        field.returnKeyType = enter
        field.enablesReturnKeyAutomatically = automaticReturn
        if automaticReturn {
          let submit = UIAction { [weak field] _ in field?.accessibilityLabel = "Submitted" }
          field.addAction(submit, for: .editingDidEndOnExit)
        }
        field.isSecureTextEntry = secure
        field.autocapitalizationType = caps
        field.borderStyle = .roundedRect
        field.keyboardAppearance = appearance
        if caps == .allCharacters { field.autocorrectionType = .no }
        return field
      }

      func updateUIView(_: UITextField, context _: Context) {
        // Traits are fixed for the life of each probe field.
      }
    }

    var body: some View {
      Grid {
        GridRow {
          Field(label: "Email", type: .emailAddress, enter: .next)
          Field(label: "URL", type: .URL, enter: .go)
        }
        GridRow {
          Field(label: "Search", type: .webSearch, enter: .search, automaticReturn: true)
          Field(label: "Numbers", type: .numbersAndPunctuation)
        }
        GridRow {
          Field(label: "Integer", type: .numberPad)
          Field(label: "Decimal", type: .decimalPad)
        }
        GridRow {
          Field(label: "Social", type: .twitter, enter: .send)
          Field(label: "Name", caps: .words)
        }
        GridRow {
          Field(label: "Code", type: .asciiCapable, caps: .allCharacters)
          Field(label: "Phone", type: .phonePad)
        }
        GridRow {
          Field(label: "Password", secure: true)
          Field(label: "Message", enter: .send, automaticReturn: true, caps: .sentences, appearance: .default)
        }
      }
      .padding(.horizontal)
      .fixedSize(horizontal: false, vertical: true)
    }
  }
#endif
