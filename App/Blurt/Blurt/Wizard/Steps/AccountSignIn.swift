import AssemblyAI
import AuthenticationServices
import BlurtAssemblyAI

#if os(macOS)
  import AppKit
#else
  import UIKit
#endif

/// Runs the browser half of "Sign in with AssemblyAI": opens the consent page in
/// a web authentication session and hands the redirect to `AssemblyAIAccount`,
/// which owns everything either side of it (PKCE, the exchange, storage).
///
/// Not ephemeral on purpose: a member already signed in to the dashboard in
/// their browser only has to approve.
///
/// The iPhone app compiles this same file (App/BlurtiOS/project.yml): only the
/// window the sheet hangs off differs.
final class AccountSignIn: NSObject {
  private var session: ASWebAuthenticationSession?
  #if !os(macOS)
    private var anchorProvider: AnchorProvider?
  #endif

  /// Signs in and reports how it ended. A closed window is `.cancelled`.
  func run(_ account: AssemblyAIAccount) async -> SignInOutcome {
    guard let authorization = account.beginSignIn(),
      let scheme = authorization.configuration.callbackScheme
    else {
      return .failed(.unavailable)
    }

    #if !os(macOS)
      guard let anchor = Self.currentPresentationAnchor() else {
        return .cancelled
      }
      // Retained for the session's lifetime because `presentationContextProvider` is weak.
      let provider = AnchorProvider(fallback: anchor)
      anchorProvider = provider
    #endif

    let callback: URL? = await withCheckedContinuation { continuation in
      // A session that fails to start may or may not also call its handler, and
      // a continuation resumed twice traps, so whichever comes first wins.
      let resume = ResumeOnce(continuation)
      let authSession = ASWebAuthenticationSession(
        url: authorization.url, callback: .customScheme(scheme)
      ) { @Sendable url, _ in
        // An error here is the user closing the window (or the session failing to
        // start); either way there is no redirect to finish.
        resume(url)
      }
      #if os(macOS)
        authSession.presentationContextProvider = self
      #else
        authSession.presentationContextProvider = provider
      #endif
      authSession.prefersEphemeralWebBrowserSession = false
      session = authSession
      if !authSession.start() { resume(nil) }
    }
    session = nil
    #if !os(macOS)
      anchorProvider = nil
    #endif
    guard let callback else {
      return .cancelled
    }
    return await account.completeSignIn(authorization, callback: callback)
  }

  func cancel() {
    session?.cancel()
    session = nil
  }

  #if !os(macOS)
    fileprivate static func currentPresentationAnchor() -> ASPresentationAnchor? {
      let scenes = UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }
      let windows = scenes.flatMap(\.windows)
      if let window = windows.first(where: \.isKeyWindow) ?? windows.first {
        return window
      }
      guard let scene = scenes.first else {
        return nil
      }
      return ASPresentationAnchor(windowScene: scene)
    }
  #endif
}

#if os(macOS)
  extension AccountSignIn: ASWebAuthenticationPresentationContextProviding {
    nonisolated func presentationAnchor(for _: ASWebAuthenticationSession) -> ASPresentationAnchor {
      MainActor.assumeIsolated {
        NSApp.keyWindow ?? NSApp.windows.first(where: \.isVisible) ?? ASPresentationAnchor()
      }
    }
  }
#else
  private final class AnchorProvider: NSObject, ASWebAuthenticationPresentationContextProviding {
    private let fallback: ASPresentationAnchor

    init(fallback: ASPresentationAnchor) {
      self.fallback = fallback
    }

    nonisolated func presentationAnchor(for _: ASWebAuthenticationSession) -> ASPresentationAnchor {
      MainActor.assumeIsolated {
        AccountSignIn.currentPresentationAnchor() ?? fallback
      }
    }
  }
#endif
