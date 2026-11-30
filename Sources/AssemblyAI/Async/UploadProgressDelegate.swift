import Foundation

/// Hears an upload's bytes go out and reports the share sent, 0 to 1 — the
/// async API's `POST /v2/upload`, for the Library's progress bar. A task
/// delegate, so it sees only the request it was handed to.
final class UploadProgressDelegate: NSObject, URLSessionTaskDelegate, Sendable {
  private let report: @Sendable (Double) -> Void

  init(_ report: @escaping @Sendable (Double) -> Void) {
    self.report = report
  }

  func urlSession(
    _: URLSession,
    task _: URLSessionTask,
    didSendBodyData _: Int64,
    totalBytesSent: Int64,
    totalBytesExpectedToSend: Int64
  ) {
    // An unknown length (`NSURLSessionTransferSizeUnknown`, -1) has no share to report.
    guard totalBytesExpectedToSend > 0 else {
      return
    }
    report(min(1, Double(totalBytesSent) / Double(totalBytesExpectedToSend)))
  }
}
