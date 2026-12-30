import AssemblyAI
import AuthenticationServices
import BlurtAssemblyAI
import BlurtEngine
import Foundation
import Observation
// swiftlint:disable:next unused_import - loads _AuthenticationServices_SwiftUI for WebAuthenticationSession.
import SwiftUI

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
    using session: WebAuthenticationSession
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
        let outcome = await signIn(account, using: session)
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
    using session: WebAuthenticationSession
  ) async -> SignInOutcome {
    guard let authorization = account.beginSignIn(),
      let scheme = authorization.configuration.callbackScheme
    else {
      return .failed(.unavailable)
    }
    let callback: URL
    do {
      callback = try await session.authenticate(
        using: authorization.url,
        callback: .customScheme(scheme),
        preferredBrowserSession: .shared,
        additionalHeaderFields: [:]
      )
    } catch {
      return .cancelled
    }
    return await account.completeSignIn(authorization, callback: callback)
  }
}
