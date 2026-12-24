import Foundation
import SwiftParser
import SwiftSyntax

// Count a type and all its extensions in one module. Each nested type has its
// own budget. Comments, blank lines and lines that only close delimiters are
// free. Shared sources are counted once under their owning directory.
let limit = 600
let writers = [
  "BlurtEngine.DictationSession.phase": "setPhase",
  "BlurtEngine.TranscriptsModel.state": "transition",
  "BlurtiOSCore.KeyboardModel.localError": "setLocalError",
  "BlurtiOSCore.KeyboardRecording.phase": "setPhase",
]
let persistence: Set<String> = [
  "save", "write", "copyItem", "moveItem", "replaceItemAt", "truncate", "seek", "seekToEnd",
  "createDirectory", "removeItem",
]
let noSwiftUIModules: Set<String> = ["BlurtEngine", "BlurtiOSCore"]
let forbiddenSDKImports: Set<String> = ["BlurtEngine", "BlurtAssemblyAI"]

func hasLeadingComment(_ node: Syntax) -> Bool {
  node.leadingTrivia.contains { piece in
    switch piece {
    case .lineComment, .docLineComment, .blockComment, .docBlockComment: true
    default: false
    }
  }
}

func enclosingDecl(_ node: Syntax) -> Syntax? {
  var current: Syntax? = node
  while let cursor = current {
    if cursor.isProtocol(DeclSyntaxProtocol.self) { return cursor }
    current = cursor.parent
  }
  return nil
}

// Inspect discarded try? results. A conditional binding that handles the nil
// case is legitimate. Match the outer call only, never a read or a comment
// that happens to mention a writer.
func droppedWrite(_ attempt: TryExprSyntax) -> String? {
  guard attempt.questionOrExclamationMark?.text == "?" else { return nil }
  let expression = attempt.expression.as(AwaitExprSyntax.self)?.expression ?? attempt.expression
  guard let call = expression.as(FunctionCallExprSyntax.self) else { return nil }
  let method =
    call.calledExpression.as(MemberAccessExprSyntax.self)?.declName.baseName.text
    ?? call.calledExpression.as(DeclReferenceExprSyntax.self)?.baseName.text
  guard let method, persistence.contains(method) else { return nil }
  if attempt.parent?.is(CodeBlockItemSyntax.self) == true { return method }
  if let binding = attempt.parent?.parent?.as(PatternBindingSyntax.self),
    binding.pattern.is(WildcardPatternSyntax.self)
  {
    return method
  }
  if let sequence = attempt.parent?.parent?.as(SequenceExprSyntax.self),
    sequence.elements.first?.is(DiscardAssignmentExprSyntax.self) == true
  {
    return method
  }
  return nil
}

struct Audit {
  var issues: [String] = []
  var sizes: [String: Int] = [:]
  var writes: [String: Int] = [:]
  var declarations: Set<String> = []

  mutating func scan(_ path: String, _ source: String) {
    let parts = path.split(separator: "/")
    let module = String(parts[parts[0] == "App" && parts[1] != "Shared" ? 2 : 1])
    let tree = Parser.parse(source: source)
    let locations = SourceLocationConverter(fileName: path, tree: tree)
    var lines: [String: Set<Int>] = [:]

    func line(_ node: Syntax) -> Int {
      locations.location(for: node.positionAfterSkippingLeadingTrivia).line
    }

    func key(_ target: ExprSyntax, in owner: String) -> String {
      let text = target.tokens(viewMode: .sourceAccurate).map(\.text).joined()
      for prefix in ["self.", "self?.", "self!."] where text.hasPrefix(prefix) {
        return owner + "." + text.dropFirst(prefix.count)
      }
      return owner + "." + text
    }

    func walk(_ node: Syntax, owner: String, function: String?) {
      if let block = node.as(MemberBlockSyntax.self), let parent = block.parent {
        let name =
          parent.as(ExtensionDeclSyntax.self)?.extendedType.trimmedDescription
          ?? parent.asProtocol(NamedDeclSyntax.self)?.name.text
        if let name {
          for member in block.members {
            walk(Syntax(member), owner: owner + "." + name, function: nil)
          }
          return
        }
      }
      if let token = node.as(TokenSyntax.self) {
        if owner != module, !["}", "]", ")", ",", ""].contains(token.text) {
          lines[owner, default: []].insert(line(node))
        }
        return
      }
      if let imported = node.as(ImportDeclSyntax.self) {
        let importedModule = imported.path.first?.name.text ?? ""
        if noSwiftUIModules.contains(module), importedModule == "SwiftUI" {
          issues.append("\(path):\(line(node)): \(module) must not import SwiftUI")
        }
        if module == "AssemblyAI", forbiddenSDKImports.contains(importedModule) {
          issues.append("\(path):\(line(node)): AssemblyAI SDK must not import \(importedModule)")
        }
      }
      if module == "AssemblyAI", let segment = node.as(StringSegmentSyntax.self),
        segment.content.text.localizedCaseInsensitiveContains("blurt")
      {
        issues.append("\(path):\(line(node)): AssemblyAI SDK must not contain Blurt-specific string literals")
      }
      if let attr = node.as(AttributeSyntax.self),
        attr.attributeName.trimmedDescription == "unchecked",
        let decl = enclosingDecl(node), !hasLeadingComment(decl)
      {
        issues.append("\(path):\(line(node)): document why @unchecked Sendable is safe with a leading comment")
      }
      if let modifier = node.as(DeclModifierSyntax.self),
        modifier.name.text == "nonisolated",
        modifier.detail?.detail.text == "unsafe",
        let decl = enclosingDecl(node), !hasLeadingComment(decl)
      {
        issues.append("\(path):\(line(node)): document why nonisolated(unsafe) is safe with a leading comment")
      }
      if let attempt = node.as(TryExprSyntax.self), let method = droppedWrite(attempt) {
        issues.append("\(path):\(line(node)): handle failure of \(method) instead of discarding it with try?")
      }
      if let variable = node.as(VariableDeclSyntax.self), function == nil {
        for binding in variable.bindings {
          let key = owner + "." + binding.pattern.trimmedDescription
          if writers[key] != nil {
            declarations.insert(key)
            if !variable.modifiers.contains(where: { $0.trimmedDescription == "private(set)" }) {
              issues.append("\(path):\(line(node)): protect \(key) with private(set)")
            }
          }
        }
      }
      if let reference = node.as(InOutExprSyntax.self) {
        let key = key(reference.expression, in: owner)
        if writers[key] != nil { issues.append("\(path):\(line(node)): do not pass \(key) as inout") }
      }
      if let sequence = node.as(SequenceExprSyntax.self), let lhs = sequence.elements.first,
        sequence.elements.dropFirst().first?.is(AssignmentExprSyntax.self) == true
      {
        let key = key(lhs, in: owner)
        if let writer = writers[key] {
          writes[key, default: 0] += 1
          if function != writer {
            issues.append("\(path):\(line(node)): write \(key) only in \(writer)")
          }
        }
      }
      let scope = node.as(FunctionDeclSyntax.self)?.name.text ?? function
      for child in node.children(viewMode: .sourceAccurate) {
        walk(child, owner: owner, function: scope)
      }
    }
    walk(Syntax(tree), owner: module, function: nil)
    for (name, numbers) in lines { sizes[name, default: 0] += numbers.count }
  }

  func findings() -> [String] {
    var result = issues
    for (key, writer) in writers where !declarations.contains(key) || writes[key] != 1 {
      result.append("\(key) must be declared and assigned exactly once in \(writer)")
    }
    for (key, size) in sizes where size > limit {
      result.append("\(key) has \(size) code lines including extensions (limit \(limit)). Extract a responsibility.")
    }
    return result.sorted()
  }
}

// Exercise the real parser and aggregation on good and bad in-memory files.
// Run before every scan, including in CI. A stale rule cannot silently pass.
func selfTest() -> Bool {
  let path = "Sources/BlurtEngine/Probe.swift"
  var probe = Audit()
  probe.scan(
    path,
    """
    actor DictationSession {
      private(set) var phase = 0
      func setPhase(_ value: Int) {
        self.phase = value
        // try? store.save()
        if (try? store.write()) != nil { log("phase = 10") }
      }
    }
    /// Safe because it is immutable after init.
    final class SafeBox: @unchecked Sendable {
      /// Confined to the serial queue.
      nonisolated(unsafe) var token: Int = 0
    }
    """)
  let key = "BlurtEngine.DictationSession.phase"
  guard probe.issues.isEmpty, probe.writes[key] == 1, probe.declarations.contains(key) else { return false }
  probe.scan(
    path,
    """
    import SwiftUI
    final class UndocumentedBox: @unchecked Sendable {
      nonisolated(unsafe) var token: Int = 0
    }
    extension DictationSession {
      func wrong() {
        self?.phase = 3
        phase = 2
        change(&self.phase)
        try? file?.write(from: buffer)
        let _ = try? writer.truncate(atOffset: 0)
        _ = try? await store.save(items)
        try? FileManager.default.moveItem(at: a, to: b)
        try? FileManager.default.createDirectory(at: a, withIntermediateDirectories: true)
        try? FileManager.default.removeItem(at: a)
      }
    }
    """)
  guard probe.issues.count == 12, probe.writes[key] == 3 else { return false }
  var sdkProbe = Audit()
  sdkProbe.scan(
    "Sources/AssemblyAI/Probe.swift",
    """
    import BlurtEngine
    let agent = "Blurt/1.0"
    """)
  guard sdkProbe.issues.count == 2 else { return false }
  var sizes = Audit()
  let body = String(repeating: "  let item = 1\n", count: limit / 2)
  sizes.scan(path, "struct Large {\n\(body)}")
  sizes.scan("Sources/BlurtEngine/Other.swift", "extension Large {\n\(body)}")
  sizes.scan("Sources/AssemblyAI/Other.swift", "struct Large {\n\(body)}")
  guard sizes.sizes["BlurtEngine.Large"] == limit,
    !sizes.findings().contains(where: { $0.contains("Large") })
  else { return false }
  sizes.scan(path, "extension Large { func extra() {} }")
  return sizes.findings().contains { $0.contains("BlurtEngine.Large") }
}

guard selfTest() else {
  print("error: Swift design check failed its self-test")
  exit(1)
}
let files = FileHandle.standardInput.readDataToEndOfFile().split(separator: 0)
if CommandLine.arguments.dropFirst().first == "--self-test" { exit(0) }
var audit = Audit()
for file in files {
  let path = String(decoding: file, as: UTF8.self)
  do {
    try audit.scan(path, String(contentsOfFile: path, encoding: .utf8))
  } catch {
    print("error: unable to read \(path): \(error)")
    exit(1)
  }
}
let findings = audit.findings()
for finding in findings { print("error: \(finding)") }
if !findings.isEmpty { exit(1) }
print("Swift design: \(files.count) files, \(audit.sizes.count) types, \(writers.count) lifecycle writers")
