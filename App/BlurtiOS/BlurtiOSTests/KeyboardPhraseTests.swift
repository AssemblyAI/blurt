import Foundation
import Testing

@testable import BlurtiOSCore

@MainActor
@Suite("Whole phrases on the English keyboard")
struct KeyboardPhraseTests {
  private final class BundleToken {}

  private struct Case: Decodable {
    let keys: String
  }

  @Test("Replay each key and retain corrections across Space commits")
  func replay() async throws {
    // BLURT_PHRASES_FILE replays a larger corpus kept outside the bundle.
    let override = ProcessInfo.processInfo.environment["BLURT_PHRASES_FILE"].map { URL(fileURLWithPath: $0) }
    let resource = override ?? Bundle(for: BundleToken.self).url(forResource: "phrases", withExtension: "json")
    let data = try Data(contentsOf: #require(resource))
    let corpus = try JSONDecoder().decode([String: [Case]].self, from: data)
    let split = ProcessInfo.processInfo.environment["BLURT_PHRASES"] ?? "dev"
    let samples = try #require(corpus[split])
    try #require(!samples.isEmpty)
    let bar = KeyboardSuggestions.withModels()
    try #require(bar.predictor != nil)
    var costs: [UInt64] = []
    for sample in samples {
      // Give other main-actor tests a turn between independent phrases.
      // Keep the entire keystroke measurement synchronous.
      await Task.yield()
      bar.reset()
      let proxy = FakeProxy()
      proxy.autocapitalizationType = .none
      var trace: [String] = []
      var offered: [String] = []
      for (index, key) in (sample.keys + " ").enumerated() {
        // The public completion benchmarks read the bar as it stood before the closing Space.
        if index == sample.keys.count { offered = bar.choices }
        let start = DispatchTime.now().uptimeNanoseconds
        bar.correct(before: String(key), in: proxy)
        proxy.insertText(String(key))
        bar.typed(in: proxy, terms: [])
        costs.append(DispatchTime.now().uptimeNanoseconds - start)
        if key == " " { trace.append(proxy.before) }
      }
      #expect(trace.count == sample.keys.split(separator: " ").count)
      print("PHRASE|\(split)|Engine|\(sample.keys)|\(trace.joined(separator: "|"))|")
      print("CHOICES|\(split)|\(sample.keys)|\(offered.joined(separator: "\t"))|")
    }
    costs.sort()
    let median = costs[(costs.count - 1) / 2]
    let tail = costs[(costs.count * 95 - 1) / 100]
    print("ENGINE_NS|\(split)|keys=\(costs.count)|p50=\(median)|p95=\(tail)|")
  }
}
