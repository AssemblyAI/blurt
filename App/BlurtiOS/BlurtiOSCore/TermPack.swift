import AssemblyAI
import BlurtEngine
import CoreTransferable
import Foundation
import UniformTypeIdentifiers

/// A list of key terms on its way to a friend — a group chat's names and
/// slang, so everyone's dictation gets them right. Shared as a `.blurtterms`
/// file (the share sheet writes it), opened by a tap; also readable from a
/// `blurt://terms?add=a,b,c&name=…&from=…` link.
package nonisolated struct TermPack: Codable, Identifiable, Transferable {
  package enum ReadError: Error {
    case tooLarge
    case invalid
  }

  /// A file over this size, or a term, name or sender longer than a line, is
  /// refused. The term count is held to the request's own cap,
  /// `KeyTerms.termCap`, which is also as many as a list is worth.
  package static let fileCap = 64 * 1_024
  package static let lengthCap = 80

  package static var transferRepresentation: some TransferRepresentation {
    FileRepresentation(exportedContentType: .blurtTerms) { pack in
      let url = FileManager.default.temporaryDirectory
        .appendingPathComponent(pack.fileStem, isDirectory: false)
        .appendingPathExtension("blurtterms")
      let encoder = JSONEncoder()
      encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
      try encoder.encode(pack).write(to: url, options: .atomic)
      return SentTransferredFile(url)
    }
  }

  package var name: String
  package var from: String?
  package var terms: [String]

  package var id: String { "\(name)|\(from ?? "")|\(terms.joined(separator: ","))" }

  /// The shared file's name: the list's name with anything a file name can't
  /// carry taken out, or a plain one when nothing is left.
  var fileStem: String {
    let stem = name.components(separatedBy: CharacterSet.alphanumerics.union(.whitespaces).inverted)
      .joined()
      .trimmingCharacters(in: .whitespaces)
    return stem.isEmpty ? "Blurt key terms" : stem
  }

  /// The list as plain text, for the message beside the file — a friend
  /// without Blurt still gets the words.
  package var plainText: String {
    let lead = from.map { "\($0)'s Blurt key terms" } ?? "Blurt key terms"
    return "\(lead) (\(name)): \(KeyTermList.join(terms))"
  }

  package init(name: String, from: String?, terms: [String]) {
    self.name = name
    self.from = from
    self.terms = terms
  }

  /// Whether a URL is meant to be a pack at all — a `.blurtterms` file or a
  /// `blurt://terms` link — so a broken one can be reported rather than
  /// ignored.
  package static func looksLikePack(_ url: URL) -> Bool {
    if url.isFileURL {
      return url.pathExtension.lowercased() == "blurtterms"
    }
    return url.scheme == BlurtShared.urlScheme && url.host() == "terms"
  }

  /// A pack from a file tapped in Messages or a terms link. Throw for
  /// anything else the app is asked to open, or a pack over the caps. A file
  /// iOS handed over in the app's Inbox is deleted once read.
  package static func from(_ url: URL) throws(ReadError) -> Self {
    guard looksLikePack(url) else { throw .invalid }
    if url.isFileURL {
      let accessing = url.startAccessingSecurityScopedResource()
      defer {
        if url.path.contains("/Inbox/") { try? FileManager.default.removeItem(at: url) }
        if accessing { url.stopAccessingSecurityScopedResource() }
      }
      // Bound the read itself. A reused URL can have stale size metadata after an export.
      guard let handle = try? FileHandle(forReadingFrom: url) else { throw .invalid }
      defer { try? handle.close() }
      guard let data = try? handle.read(upToCount: fileCap + 1) else { throw .invalid }
      guard data.count <= fileCap else { throw .tooLarge }
      guard let pack = try? JSONDecoder().decode(Self.self, from: data) else { throw .invalid }
      return try pack.capped()
    }
    guard let items = URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems else {
      throw .invalid
    }
    let value = { (name: String) in items.first { $0.name == name }?.value }
    return try Self(
      name: value("name") ?? "Shared key terms", from: value("from"), terms: KeyTermList.parse(value("add") ?? "")
    ).capped()
  }

  /// The pack within the caps, rejecting an empty list.
  private func capped() throws(ReadError) -> Self {
    let kept = KeyTermList.parse(KeyTermList.join(terms)).filter { $0.count <= Self.lengthCap }
    let keptTerms = Array(kept.prefix(KeyTerms.termCap))
    guard !keptTerms.isEmpty else {
      throw .invalid
    }
    return Self(
      name: name.trimmedNonEmpty().map { String($0.prefix(Self.lengthCap)) } ?? "Shared key terms",
      from: from.trimmedNonEmpty().map { String($0.prefix(Self.lengthCap)) },
      terms: keptTerms
    )
  }
}

extension UTType {
  /// A shared list of Blurt key terms: JSON, `.blurtterms`, declared in
  /// `project.yml` so a tap on one in Messages opens Blurt.
  package nonisolated static let blurtTerms = UTType(exportedAs: "com.assemblyai.blurt.terms", conformingTo: .json)
}
