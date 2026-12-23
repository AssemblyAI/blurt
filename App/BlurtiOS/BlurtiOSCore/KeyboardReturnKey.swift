package import UIKit

/// Return key variants mapped from `UIReturnKeyType`.
package nonisolated enum KeyboardReturnKey: Equatable, Hashable, Sendable {
  case `return`
  case done
  case go
  case join
  case next
  case route
  case search
  case send
  case `continue`
  case emergencyCall

  package var title: String {
    switch self {
    case .return:
      "return"

    case .done:
      "done"

    case .go:
      "go"

    case .join:
      "join"

    case .next:
      "next"

    case .route:
      "route"

    case .search:
      "search"

    case .send:
      "send"

    case .continue:
      "continue"

    case .emergencyCall:
      "emergency"
    }
  }

  package var accessibilityLabel: String {
    switch self {
    case .return:
      "Return"

    case .done:
      "Done"

    case .go:
      "Go"

    case .join:
      "Join"

    case .next:
      "Next"

    case .route:
      "Route"

    case .search:
      "Search"

    case .send:
      "Send"

    case .continue:
      "Continue"

    case .emergencyCall:
      "Emergency Call"
    }
  }

  /// SF Symbol used on iOS 26+ Liquid Glass keyboards.
  package var glassSymbol: String? {
    switch self {
    case .return:
      "return"

    case .next:
      "chevron.right"

    case .search:
      "magnifyingglass"

    case .go:
      "arrow.right"

    case .send:
      "arrow.up"

    case .done:
      "checkmark"

    default:
      nil
    }
  }

  /// Whether Apple renders this return key with the system blue accent fill.
  package var isAccented: Bool {
    switch self {
    case .go, .search, .send, .done, .join, .route, .continue:
      true

    case .return, .next, .emergencyCall:
      false
    }
  }

  package init(uiReturnKeyType: UIReturnKeyType) {
    switch uiReturnKeyType {
    case .go:
      self = .go

    case .google, .search, .yahoo:
      self = .search

    case .join:
      self = .join

    case .next:
      self = .next

    case .route:
      self = .route

    case .send:
      self = .send

    case .done:
      self = .done

    case .emergencyCall:
      self = .emergencyCall

    case .continue:
      self = .continue

    default:
      self = .return
    }
  }
}
