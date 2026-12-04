import Foundation
import Synchronization

#if canImport(FoundationNetworking)
  import FoundationNetworking
#endif

/// Hears an upload's bytes go out and reports the share sent, 0 to 1 — the
/// async API's `POST /v2/upload`, for the Library's progress bar. A task
/// delegate, so it sees only the request it was handed to.
///
/// `URLSession` calls it for every few kilobytes; a step under half a percent
/// is dropped here, where the calls arrive, so a long recording's upload
/// costs its caller a couple of hundred reports rather than thousands.
final class UploadProgressDelegate: NSObject, URLSessionTaskDelegate, Sendable {
  /// The smallest step worth reporting: a bar wouldn't visibly move for less.
  static let minimumStep = 0.005

  private let report: @Sendable (Double) -> Void
  /// The share last reported; below zero before the first.
  private let lastReported = Mutex(-1.0)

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
    let fraction = min(1, Double(totalBytesSent) / Double(totalBytesExpectedToSend))
    // A retry starts over from zero, a step back well past `minimumStep`, so it reports too.
    // The end is always reported, but once: the callbacks after the last byte
    // repeat it.
    let isStep = lastReported.withLock { last in
      guard fraction != last, fraction == 1 || abs(fraction - last) >= Self.minimumStep else {
        return false
      }
      last = fraction
      return true
    }
    if isStep { report(fraction) }
  }
}
