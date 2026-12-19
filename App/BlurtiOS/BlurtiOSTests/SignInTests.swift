import AssemblyAI
import BlurtAssemblyAI
import BlurtEngine
import BlurtiOSCore
import Foundation
import Testing

@testable import BlurtiOS

/// Sign in with AssemblyAI as the iPhone build turns it on: the Mac app's
/// xcconfigs baked into this app's Info.plist (App/BlurtiOS/project.yml).
@Suite("Sign in with AssemblyAI on iPhone")
@MainActor
struct SignInTests {
  @Test("the app's Info.plist turns sign-in on, with the Mac app's Connected App and redirect")
  func configured() throws {
    // Hosted tests run inside the app, so the main bundle is the app's.
    let info = try #require(Bundle.main.infoDictionary)
    let configuration = try #require(OAuthConfiguration.blurt(infoDictionary: info))
    #expect(configuration.redirectURI == OAuthConfiguration.blurtRedirectURI)
    #expect(configuration.callbackScheme == "com.assemblyai.blurt")
    #expect(configuration.authorizeURL.scheme == "https")
  }

  @Test("a Keychain fault refers to the current device on both iPhone and iPad")
  func keychainWording() {
    let text = SignInFailure.keychain.failureReport.inlineText
    #expect(text.contains("the keychain on this device"))
    #expect(!text.contains("Mac"))
  }

  @Test("the test host's coordinator has no Connected App, so nothing opens a browser")
  func testHostHasNoSignIn() {
    let coordinator = DictationCoordinator(
      window: ListeningWindow(store: .scratch()),
      defaults: freshDefaults(),
      apiKey: APIKeyModel(keyStore: InMemoryAPIKeyStore())
    )
    #expect(!coordinator.account.isAvailable)
    #expect(coordinator.account.status == .signedOut)
  }
}
