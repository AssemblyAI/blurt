import AVFoundation
import BlurtEngine
import Foundation
import Synchronization
import Testing

@testable import BlurtiOS

/// `WindowedAudioSource.hold()` transitions while `startRunning()` is in flight
/// on the control queue, verifying `isOpen` and concurrent `start()` presses.
@Suite("Windowed audio source hold transitions")
struct WindowedAudioSourceHoldTests {
  nonisolated private final class FakeCaptureDriver: CaptureSessionDriving, @unchecked Sendable {
    private struct State {
      var running = false
      var interrupted = false
      var runningAfterStart = true
      var gateNextStart = false
      var waitingInStart = false
      var startCalls = 0
    }

    private let state = Mutex(State())
    private let startGate = DispatchSemaphore(value: 0)

    var isRunning: Bool { state.withLock { $0.running } }
    var isInterrupted: Bool { state.withLock { $0.interrupted } }
    var notificationObject: AnyObject? { nil }
    var isWaitingInStart: Bool { state.withLock { $0.waitingInStart } }
    var startCalls: Int { state.withLock { $0.startCalls } }

    func armStartGate() {
      state.withLock { $0.gateNextStart = true }
    }

    func failNextStart() {
      state.withLock { $0.runningAfterStart = false }
    }

    func releaseStartGate() {
      startGate.signal()
    }

    func configure(output _: AVCaptureAudioDataOutput) {
      // No capture hardware to configure in unit tests.
    }

    func startRunning() {
      let shouldWait = state.withLock { state in
        state.startCalls += 1
        guard state.gateNextStart else {
          return false
        }
        state.gateNextStart = false
        state.waitingInStart = true
        return true
      }
      if shouldWait {
        // Unbounded on purpose: every test that arms the gate releases it in a
        // `defer`. A timeout here once fired first on a loaded simulator, ending
        // the start before the test (main actor) ever saw `isWaitingInStart`.
        // This blocks the source's control queue, never the cooperative pool.
        startGate.wait()
        state.withLock { $0.waitingInStart = false }
      }
      state.withLock { state in
        state.running = state.runningAfterStart
        state.runningAfterStart = true
      }
    }

    func stopRunning() {
      state.withLock { $0.running = false }
    }
  }

  private static let liveChunk = Data(repeating: 0x01, count: 3_200)

  @Test("hold() keeps isOpen true while AVCaptureSession startRunning() is in flight")
  func holdKeepsSourceOpenWhileStarting() async throws {
    let driver = FakeCaptureDriver()
    let source = WindowedAudioSource(driver: driver)
    try await source.open()
    await source.park()
    #expect(source.isOpen)
    #expect(!driver.isRunning)

    driver.armStartGate()
    defer { driver.releaseStartGate() }

    let holdTask = Task { try await source.hold() }
    #expect(await until { driver.isWaitingInStart })
    #expect(source.isOpen)
    #expect(source.isHeldOpen)

    driver.releaseStartGate()
    try await holdTask.value
    #expect(source.isOpen)
    #expect(driver.isRunning)
    await source.close()
  }

  @Test("a press arriving while hold() is starting waits for bring-up instead of failing with windowClosed")
  func concurrentStartDuringHoldWaitsAndRecords() async throws {
    let driver = FakeCaptureDriver()
    let source = WindowedAudioSource(driver: driver)
    try await source.open()
    await source.park()

    driver.armStartGate()
    defer { driver.releaseStartGate() }

    let holdTask = Task { try await source.hold() }
    #expect(await until { driver.isWaitingInStart })

    let startTask = Task { _ = try await source.start() }
    #expect(await until { source.feed.isCapturing })
    // The press has armed its first-frame wait (`isCapturing` follows the
    // arm), which latches a frame delivered now. Delivering it only after the
    // bring-up raced the wait's real 3 s timeout, which a loaded simulator lost.
    source.deliverCapturedPCM(Self.liveChunk)

    driver.releaseStartGate()
    try await holdTask.value
    try await startTask.value

    #expect(source.stop() == Self.liveChunk.count)
    #expect(driver.isRunning)
    await source.close()
  }

  @Test("a failed hold() clears the in-flight transition flag and drops isOpen")
  func failedHoldDropsOpenStateAndClearsHoldingFlag() async throws {
    let driver = FakeCaptureDriver()
    let source = WindowedAudioSource(driver: driver)
    try await source.open()
    await source.park()

    driver.armStartGate()
    driver.failNextStart()
    defer { driver.releaseStartGate() }

    let holdTask = Task { try await source.hold() }
    #expect(await until { driver.isWaitingInStart })
    #expect(source.isOpen)

    driver.releaseStartGate()
    await #expect(throws: ListeningSourceFailure.runtimeError(code: 0)) { try await holdTask.value }
    #expect(!source.isOpen)

    do {
      _ = try await source.start()
      Issue.record("expected start() to report closed session after failed hold()")
    } catch BlurtError.audioCaptureFailed(let underlying) {
      #expect(underlying as? ListeningSourceFailure == .windowClosed)
    }
    await source.close()
  }

  @Test("hold() before open() is a no-op and keeps isOpen false")
  func holdBeforeOpenDoesNotStart() async throws {
    let driver = FakeCaptureDriver()
    let source = WindowedAudioSource(driver: driver)
    try await source.hold()
    #expect(!source.isOpen)
    #expect(!driver.isRunning)
    #expect(driver.startCalls == 0)
    await source.close()
  }
}
