public import AssemblyAI
public import BlurtEngine

// Maps AssemblyAI SDK errors onto `BlurtEngine`'s provider-neutral network
// diagnoses so Mac and iPhone surfaces show specific, actionable copy for rate
// limits, server outages, captive-portal HTML pages, and stalled TTS streams.
extension AssemblyAIError: NetworkFailureProviding {
  public var networkFailure: NetworkFailure? {
    switch self {
    case .http(let status, _):
      if status == 429 {
        return .rateLimited
      }
      if status == 0 || status >= 500 {
        return .serviceUnavailable
      }
      return nil

    case .malformedResponse:
      return .unexpectedResponse

    case .audioTooShort, .recordingTooLarge:
      return nil
    }
  }
}

extension GatewayChatError: NetworkFailureProviding {
  public var networkFailure: NetworkFailure? {
    switch self {
    case .status(let code):
      if code == 429 {
        return .rateLimited
      }
      if code == 0 || code >= 500 {
        return .serviceUnavailable
      }
      return nil

    case .malformed:
      return .unexpectedResponse

    case .empty:
      return nil
    }
  }
}

extension SpeechSynthesisError: NetworkFailureProviding {
  public var networkFailure: NetworkFailure? {
    switch self {
    case .timedOut:
      return .timedOut

    case .server:
      return nil
    }
  }
}
