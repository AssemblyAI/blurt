import BlurtAssemblyAI
import BlurtEngine
import CoreTransferable
import Foundation
import Testing

@testable import BlurtiOSCore

@Suite("Term packs")
struct TermPackTests {
  @Test("a blurt://terms link carries terms, a name and a sender")
  func link() throws {
    let url = try #require(URL(string: "blurt://terms?add=Rizz,Skibidi,%20rizz%20&name=Group%20chat&from=Neil"))
    let pack = try TermPack.from(url)
    #expect(pack.terms == ["Rizz", "Skibidi"])
    #expect(pack.name == "Group chat")
    #expect(pack.from == "Neil")
    let repeated = try #require(URL(string: "blurt://terms?add=First&add=Last"))
    #expect(try TermPack.from(repeated).terms == ["First"])
    let fragment = try #require(URL(string: "#details", relativeTo: url))
    #expect(throws: TermPack.ReadError.invalid) { try TermPack.from(fragment) }
  }

  @Test("a link with no terms, or any other link, is not a pack")
  func notAPack() throws {
    #expect(try TermPack.looksLikePack(#require(URL(string: "blurt://terms?add=a"))))
    #expect(try TermPack.looksLikePack(#require(URL(string: "BLURT://TERMS?add=a"))))
    #expect(try TermPack.from(#require(URL(string: "BLURT://TERMS?add=Blurt"))).terms == ["Blurt"])
    #expect(try !TermPack.looksLikePack(#require(URL(string: "blurt://start?add=a"))))
    #expect(try !TermPack.looksLikePack(#require(URL(string: "https://terms?add=a"))))
    #expect(throws: TermPack.ReadError.invalid) { try TermPack.from(#require(URL(string: "blurt://terms?add="))) }
    #expect(throws: TermPack.ReadError.invalid) { try TermPack.from(#require(URL(string: "blurt://start"))) }
    #expect(throws: TermPack.ReadError.invalid) { try TermPack.from(#require(URL(string: "blurt://start?add=a"))) }
    #expect(throws: TermPack.ReadError.invalid) { try TermPack.from(#require(URL(string: "https://terms?add=a"))) }
    #expect(throws: TermPack.ReadError.invalid) {
      try TermPack.from(#require(URL(string: "https://example.com/?add=a")))
    }
  }

  @Test("blank name and sender fall back cleanly for both links and files")
  func blankMetadataNormalizes() throws {
    let url = try #require(URL(string: "blurt://terms?add=Blurt&name=%20%20&from="))
    let fromLink = try TermPack.from(url)
    #expect(fromLink.name == "Shared key terms")
    #expect(fromLink.from == nil)

    let pack = TermPack(name: "  ", from: " \n ", terms: ["Blurt"])
    let fileURL = FileManager.default.temporaryDirectory
      .appendingPathComponent("blank-\(UUID().uuidString).blurtterms")
    try JSONEncoder().encode(pack).write(to: fileURL)
    defer { try? FileManager.default.removeItem(at: fileURL) }
    let fromFile = try TermPack.from(fileURL)
    #expect(fromFile.name == "Shared key terms")
    #expect(fromFile.from == nil)
  }

  @Test("a .blurtterms file round-trips and is parsed by the key-term rules")
  func file() throws {
    let pack = TermPack(name: "Chat", from: "Neil", terms: ["Rizz", "rizz", " Blurt "])
    let url = FileManager.default.temporaryDirectory.appendingPathComponent("test-\(UUID().uuidString).blurtterms")
    try JSONEncoder().encode(pack).write(to: url)
    defer { try? FileManager.default.removeItem(at: url) }
    let read = try TermPack.from(url)
    #expect(read.terms == ["Rizz", "Blurt"])
    #expect(read.name == "Chat")
  }

  @Test("Only shared metadata is shortened, including when a longer term is the only new entry")
  func longTerms() throws {
    let short = String(repeating: "a", count: TermPack.lengthCap)
    let long = short + "x"
    let terms = [short, long]
    let url = try #require(URL(string: "blurt://terms?name=\(long)&from=\(long)&add=\(short),\(long)"))
    let linked = try TermPack.from(url)
    #expect(linked.terms == terms)
    #expect(linked.name == short)
    #expect(linked.from == short)

    let file = FileManager.default.temporaryDirectory.appendingPathComponent("\(UUID()).blurtterms")
    try JSONEncoder().encode(TermPack(name: "Shared", from: nil, terms: terms)).write(to: file)
    defer { try? FileManager.default.removeItem(at: file) }
    let imported = try TermPack.from(file)
    #expect(imported.terms == terms)
    let edit = KeyTermEdit(KeyTermList.join(imported.terms), existing: [short])
    #expect(!edit.alreadyAdded)
    #expect(edit.additions == [long])
  }

  @Test("A shared file or link may fill both the 64 KiB and 100-term limits")
  func exactLimits() throws {
    let terms = (1...100).map(String.init)
    let bytes = 64 * 1_024
    let prefix = "blurt://terms?add=" + terms.joined(separator: ",") + "&name="
    let link = try #require(URL(string: prefix + String(repeating: "a", count: bytes - prefix.utf8.count)))
    #expect(try TermPack.from(link).terms == terms)

    let file = FileManager.default.temporaryDirectory.appendingPathComponent("\(UUID()).blurtterms")
    defer { try? FileManager.default.removeItem(at: file) }
    var data = try JSONEncoder().encode(TermPack(name: "Shared", from: nil, terms: terms))
    data.append(Data(repeating: 0x20, count: bytes - data.count))
    try data.write(to: file)
    #expect(try TermPack.from(file).terms == terms)
  }

  @Test("Oversized links and lists are refused as a whole")
  func oversized() throws {
    let tooMany = (1...101).map(String.init).joined(separator: ",")
    for value in [tooMany, String(repeating: "a", count: TermPack.fileCap)] {
      let url = try #require(URL(string: "blurt://terms?add=\(value)"))
      #expect(throws: TermPack.ReadError.tooLarge) { try TermPack.from(url) }
    }
  }

  @Test("the shared file is named for the list, with what a file name can't carry taken out")
  func fileName() {
    let url = TermPack(name: "Gym / crew!", from: nil, terms: ["a"]).exportURL
    #expect(url.lastPathComponent == "Gym  crew.blurtterms")
    #expect(!url.hasDirectoryPath)
    #expect(TermPack(name: "  ", from: nil, terms: ["a"]).fileStem == "Blurt key terms")
    #expect(TermPack(name: "../../", from: nil, terms: ["a"]).fileStem == "Blurt key terms")
  }

  @Test("the share sheet's file is the pack, as JSON a friend's Blurt reads back")
  func shared() async throws {
    let pack = TermPack(name: "Chat", from: "Neil", terms: ["Rizz", "Blurt"])
    let data = try await pack.exported(as: .blurtTerms)
    let read = try JSONDecoder().decode(TermPack.self, from: data)
    #expect(read.id == pack.id)
    #expect(TermPack(name: "Chat", from: "Neil", terms: ["Blurt", "Rizz"]).id != pack.id)
  }

  @Test("the plain text names the sender and lists the words")
  func plainText() {
    let pack = TermPack(name: "Chat", from: "Neil", terms: ["Rizz", "Blurt"])
    #expect(pack.plainText == "Neil's Blurt key terms (Chat): Rizz, Blurt")
  }

  @Test("the import message can distinguish a bad file from an oversized one")
  func readErrors() throws {
    let url = FileManager.default.temporaryDirectory.appendingPathComponent("\(UUID()).blurtterms")
    defer { try? FileManager.default.removeItem(at: url) }
    try Data(count: TermPack.fileCap + 1).write(to: url)
    #expect(throws: TermPack.ReadError.tooLarge) { try TermPack.from(url) }
    try Data("{}".utf8).write(to: url)
    #expect(throws: TermPack.ReadError.invalid) { try TermPack.from(url) }
  }

  @Test("only files directly inside the app's Documents/Inbox are removed on import, never external Inbox folders")
  func inboxDeletionScopedToAppContainer() throws {
    let externalInbox = FileManager.default.temporaryDirectory
      .appendingPathComponent("external-\(UUID().uuidString)")
      .appendingPathComponent("Inbox", isDirectory: true)
    try FileManager.default.createDirectory(at: externalInbox, withIntermediateDirectories: true)
    defer { try? FileManager.default.removeItem(at: externalInbox.deletingLastPathComponent()) }

    let validFile = externalInbox.appendingPathComponent("team.blurtterms")
    try JSONEncoder().encode(TermPack(name: "Team", from: nil, terms: ["Blurt"])).write(to: validFile)
    #expect(try TermPack.from(validFile).terms == ["Blurt"])
    #expect(FileManager.default.fileExists(atPath: validFile.path))

    let invalidFile = externalInbox.appendingPathComponent("broken.blurtterms")
    try Data("{}".utf8).write(to: invalidFile)
    #expect(throws: TermPack.ReadError.invalid) { try TermPack.from(invalidFile) }
    #expect(FileManager.default.fileExists(atPath: invalidFile.path))

    let docs = externalInbox.deletingLastPathComponent()
    #expect(TermPack.isAppInboxFile(validFile, documentsDirectory: docs))
    let nested = externalInbox.appendingPathComponent("sub/file.blurtterms")
    #expect(!TermPack.isAppInboxFile(nested, documentsDirectory: docs))
    #expect(!TermPack.isAppInboxFile(try #require(URL(string: "blurt://terms?add=Blurt")), documentsDirectory: docs))
    #expect(!TermPack.isAppInboxFile(validFile, documentsDirectory: nil))
  }
}
