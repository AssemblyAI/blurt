import BlurtAssemblyAI
import BlurtEngine
import Observation

/// Each account control owns one operation. Both apps share the task and
/// failure handling, and present the report using their own controls.
@MainActor
@Observable
final class AccountOperation {
  enum Action {
    case signIn
    case signOut
  }

  private let browser = AccountSignIn()
  private(set) var isWorking = false
  var failure: APIKeySubmission.FailureReport?

  func run(_ action: Action, on account: AssemblyAIAccount) {
    guard !isWorking else {
      return
    }
    isWorking = true
    failure = nil
    Task {
      defer { isWorking = false }
      switch action {
      case .signIn:
        if case .failed(let reason) = await browser.run(account) { failure = reason.failureReport }

      case .signOut:
        failure = await account.signOut()
      }
    }
  }

  func cancelSignIn() {
    browser.cancel()
  }
}
