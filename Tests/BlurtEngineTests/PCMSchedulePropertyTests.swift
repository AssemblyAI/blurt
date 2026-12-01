import Testing

@testable import BlurtEngine

/// `PCMSchedule` over generated arrivals: chunks of any size, arriving early,
/// on time or after the clock passed their slot, at any playback rate. Seeded,
/// so a failure replays exactly.
@Suite("PCMSchedule properties")
struct PCMSchedulePropertyTests {
  /// One chunk as it was placed.
  struct Placed {
    let now: Double
    let at: Double
    let end: Double
  }

  /// Timeline math is in `Double` seconds over a long reading: compare within a microsecond.
  static let tolerance = 1e-6
  /// Read-aloud speeds, slower and faster than real time.
  static let rates: [Double] = [0.5, 1, 1.25, 2, 3]
  static let sampleRates = [8_000, 16_000, 24_000, 48_000]

  /// A reading: chunks arriving on a clock that starts at zero and only moves forward.
  static func reading(_ schedule: inout PCMSchedule, _ rng: inout Seeded) -> [Placed] {
    var now = 0.0
    var placed: [Placed] = []
    for index in 0..<Int.random(in: 1...60, using: &rng) {
      if index > 0 {
        // Mostly a short step; sometimes a stall long enough to make the chunk late.
        now +=
          Int.random(in: 0..<5, using: &rng) == 0
          ? Double.random(in: 0...3, using: &rng) : Double.random(in: 0...0.2, using: &rng)
      }
      let frames = Int.random(in: 0...48_000, using: &rng)
      let at = schedule.place(frames: frames, now: now)
      placed.append(Placed(now: now, at: at, end: at + Double(frames) / schedule.sampleRate))
    }
    return placed
  }

  @Test("no chunk is placed in the past or over another, and a gap opens only for a late chunk")
  func placement() {
    var rng = Seeded(name: "PCMSchedule.place")
    for _ in 0..<2_000 {
      let rate = Self.rates.randomElement(using: &rng) ?? 1
      let sampleRate = Self.sampleRates.randomElement(using: &rng) ?? 24_000
      var schedule = PCMSchedule(sampleRate: sampleRate, rate: rate)
      let placed = Self.reading(&schedule, &rng)
      #expect(abs(placed[0].at - schedule.leadTime) < Self.tolerance)
      for (previous, chunk) in zip(placed, placed.dropFirst()) {
        let context = "rate \(rate): \(previous) then \(chunk)"
        #expect(chunk.at >= chunk.now, "placed in the past: \(context)")
        #expect(chunk.at >= previous.end - Self.tolerance, "overlaps the chunk before: \(context)")
        if previous.end < chunk.now {
          // Late: re-anchored a lead ahead of the clock.
          #expect(abs(chunk.at - (chunk.now + schedule.leadTime)) < Self.tolerance, "\(context)")
        } else {
          // On time: straight after the chunk before, no gap.
          #expect(abs(chunk.at - previous.end) < Self.tolerance, "\(context)")
        }
      }
      #expect(abs(schedule.nextTime - (placed.last?.end ?? 0)) < Self.tolerance)
    }
  }

  @Test("unplayed never exceeds remaining, and neither exceeds what was scheduled ahead of the clock")
  func bufferedAccounting() {
    var rng = Seeded(name: "PCMSchedule.remaining")
    for _ in 0..<2_000 {
      var schedule = PCMSchedule(sampleRate: 16_000, rate: Self.rates.randomElement(using: &rng) ?? 1)
      let placed = Self.reading(&schedule, &rng)
      let last = placed.last?.now ?? 0
      for now in [last, last + 0.01, last + Double.random(in: 0...5, using: &rng), last + 1_000] {
        let remaining = schedule.remaining(now: now)
        let unplayed = schedule.unplayed(now: now)
        // The audio still ahead: every chunk's part past the clock.
        let audioAhead = placed.reduce(0.0) { $0 + max(0, $1.end - max(now, $1.at)) }
        let context = "at \(now): remaining \(remaining), unplayed \(unplayed), audio \(audioAhead)"
        #expect(unplayed >= 0 && unplayed <= remaining + Self.tolerance, "\(context)")
        #expect(remaining <= audioAhead + schedule.leadTime + Self.tolerance, "\(context)")
        #expect(unplayed <= audioAhead + Self.tolerance, "\(context)")
        if now >= schedule.nextTime { #expect(remaining == 0 && unplayed == 0, "\(context)") }
      }
    }
  }
}
