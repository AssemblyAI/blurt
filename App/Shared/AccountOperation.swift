import AssemblyAI
import BlurtAssemblyAI
import BlurtEngine
import Foundation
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

  private var signInTask: Task<Void, Never>?
  private(set) var isWorking = false
  var failure: APIKeySubmission.FailureReport?

  func run(
    _ action: Action,
    on account: AssemblyAIAccount,
    authenticate: @escaping @MainActor (URL, String) async throws -> URL
  ) {
    guard !isWorking else {
      return
    }
    isWorking = true
    failure = nil
    let task = Task {
      defer {
        isWorking = false
        signInTask = nil
      }
      switch action {
      case .signIn:
        let outcome = await signIn(account, authenticate: authenticate)
        if case .failed(let reason) = outcome { failure = reason.failureReport }

      case .signOut:
        failure = await account.signOut()
      }
    }
    if action == .signIn {
      signInTask = task
    }
  }

  func cancelSignIn() {
    signInTask?.cancel()
    signInTask = nil
  }

  private func signIn(
    _ account: AssemblyAIAccount,
    authenticate: @MainActor (URL, String) async throws -> URL
  ) async -> SignInOutcome {
    guard let authorization = account.beginSignIn(),
      let scheme = authorization.configuration.callbackScheme
    else {
      return .failed(.unavailable)
    }
    let callback: URL
    do {
      callback = try await authenticate(authorization.url, scheme)
    } catch {
      return .cancelled
    }
    return await account.completeSignIn(authorization, callback: callback)
  }
}
