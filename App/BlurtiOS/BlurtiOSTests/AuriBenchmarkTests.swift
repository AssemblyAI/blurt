import Foundation
import Testing
import UIKit

@testable import BlurtiOSCore

/// The typing cases of the Auri iPhone Keyboard Benchmark 2026 (Feanor Labs, CC BY 4.0,
/// github.com/Feanor-Labs/auri-keyboard-benchmark-2026), typed through the suggestion bar.
/// The floors are the shipped model's scores: a change that lowers one should say why.
@MainActor
@Suite("Auri keyboard benchmark, typing cases")
struct AuriBenchmarkTests {
  private static let model: NextPiece? = {
    guard let plugins = Bundle.main.builtInPlugInsURL else {
      return nil
    }
    return try? NextPiece(folder: plugins.appending(path: "BlurtKeyboard.appex/NextWord"))
  }()

  /// A word as typed and the word Space should leave; 35 misspellings, then 15 correct words.
  private static let corrections = """
    teh:the | adn:and | thsi:this | hte:the | becuase:because | recieve:receive | \
    seperate:separate | definately:definitely | tommorow:tomorrow | adress:address | \
    accomodate:accommodate | occured:occurred | goverment:government | wierd:weird | \
    untill:until | freind:friend | acheive:achieve | enviroment:environment | begining:beginning | \
    embarass:embarrass | neccessary:necessary | recomend:recommend | writting:writing | \
    succesful:successful | calender:calendar | apparant:apparent | arguement:argument | \
    comming:coming | concious:conscious | existance:existence | foriegn:foreign | \
    grammer:grammar | independant:independent | ocassion:occasion | relevent:relevant | the:the | \
    and:and | this:this | because:because | receive:receive | separate:separate | \
    definitely:definitely | tomorrow:tomorrow | address:address | keyboard:keyboard | \
    message:message | station:station | morning:morning | accurate:accurate | context:context
    """

  /// What is typed, and the word the bar should offer for its last, unfinished word.
  private static let completions = """
    see you tomorr:tomorrow | only becau:because | the keyb:keyboard | send a mess:message | \
    stay accu:accurate | word pred:prediction | the stat:station | good morn:morning | \
    task comp:complete | auto corre:correction | English lang:language | a diffe:different | \
    very impor:important | please remem:remember | work toget:together | say somet:something | \
    user exper:experience | now avail:available | software devel:developer | the quic:quick
    """

  /// A phrase and the next word the bar should offer after its Space.
  private static let nextWords = """
    thank:you | how are:you | see you:soon | good:morning | happy:birthday | I love:you | \
    what are:you | have a:good | talk to you:later | let me:know | I do not:know | nice to:meet | \
    once upon a:time | as soon as:possible | the quick brown:fox | please let me:know | \
    can you:help | where are:you | peanut butter and:jelly | salt and:pepper
    """

  private static func cases(_ list: String) -> [(typed: String, wanted: String)] {
    list.split(separator: "|").compactMap { item in
      let halves = item.trimmingCharacters(in: .whitespaces).split(separator: ":").map(String.init)
      return halves.count == 2 ? (halves[0], halves[1]) : nil
    }
  }

  private func typing(_ keys: String) throws -> (bar: KeyboardSuggestions, text: String) {
    let proxy = FakeProxy()
    proxy.autocapitalizationType = .none
    let bar = KeyboardSuggestions()
    let loaded: NextPiece = try #require(Self.model)
    bar.predictor = loaded
    for key in keys {
      if key == " " { bar.correct(before: " ", in: proxy) }
      proxy.insertText(String(key))
      bar.typed(in: proxy, terms: [])
    }
    return (bar, proxy.before)
  }

  @Test("Space corrects the misspellings and leaves the correct words alone")
  func correction() throws {
    let missed = try Self.cases(Self.corrections).filter { item in
      try typing(item.typed + " ").text.trimmingCharacters(in: .whitespaces).lowercased() != item.wanted
    }
    #expect(missed.count <= 2, "\(missed.map(\.typed))")
  }

  @Test("The bar offers the word being typed")
  func completion() throws {
    let missed = try Self.cases(Self.completions).filter { item in
      try !typing(item.typed).bar.choices.map { $0.lowercased() }.contains(item.wanted)
    }
    #expect(missed.count <= 3, "\(missed.map(\.typed))")
  }

  @Test("The bar offers the next word")
  func nextWord() throws {
    let missed = try Self.cases(Self.nextWords).filter { item in
      try !typing(item.typed + " ").bar.choices.map { $0.lowercased() }.contains(item.wanted)
    }
    #expect(missed.count <= 5, "\(missed.map(\.typed))")
  }
}
