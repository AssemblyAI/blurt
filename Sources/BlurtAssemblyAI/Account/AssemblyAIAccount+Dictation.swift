public import AssemblyAI
public import BlurtEngine
public import Foundation

extension AssemblyAIAccount {
  /// Both hosts supply their build settings and use the same signed-in endpoint rules.
  public convenience init(infoDictionary: [String: Any], apiKey: APIKeyModel, store: SignInStore = .production) {
    self.init(
      configuration: .blurt(infoDictionary: infoDictionary),
      apiKey: apiKey,
      dictationHost: OAuthConfiguration.blurtDictationOrigin(infoDictionary: infoDictionary),
      store: store
    )
  }

  /// Read the key and origin on each request, including after sign-out or rotation.
  public func makeTranscriber(transport: any HTTPTransport = URLSession.shared) -> any TranscriberProtocol {
    let storage = apiKey.storage
    let origin = dictationOrigin
    let report = apiKey.rejectionRecorder()
    let transcriber = AssemblyAITranscriber(
      apiKeyProvider: { storage.current },
      baseURL: { origin.current ?? AssemblyAITranscriber.defaultBaseURL },
      transport: transport
    )
    return KeyRejectionReporter(transcriber) { [self] refused in
      // A renewal may replace or revalidate this key. Record the refusal first.
      report(refused)
      Task { await keyWasRejected() }
    }
  }
}
