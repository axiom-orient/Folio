import FolioOntology
import Foundation
import Yams

public struct WikiOntology: Codable, Hashable, Sendable {
  public struct Constraint: Codable, Hashable, Sendable {
    public let from: Set<String>
    public let to: Set<String>
  }
  public let revision: String
  public let types: Set<String>
  public let relations: [String: Constraint]
  public let knowledgeProfile: OntologyProfile?
  /// Unsupported knowledge semantics do not invalidate the existing document ontology.
  public let knowledgeProfileDiagnostic: String?

  public init(bytes: Data) throws {
    let fields = try Frontmatter.read(SourceText(bytes)).fields
    guard let kind = fields["kind"], try Frontmatter.string(kind) == "ontology" else {
      throw WikiError.invalidSource("Expected kind: ontology.")
    }
    let typeFields = try fields["types"].map(Frontmatter.mapping) ?? [:]
    types = Set(typeFields.keys)
    for node in typeFields.values { _ = try Frontmatter.mapping(node) }
    var constraints: [String: Constraint] = [:]
    for (predicate, node) in try fields["relations"].map(Frontmatter.mapping) ?? [:] {
      let declaration = try Frontmatter.mapping(node)
      guard let source = declaration["from"], let target = declaration["to"] else {
        throw WikiError.invalidSource("Relation \(predicate) needs from/to arrays.")
      }
      let from = Set(try Frontmatter.strings(source)); let to = Set(try Frontmatter.strings(target))
      guard !from.isEmpty, !to.isEmpty, from.isSubset(of: types), to.isSubset(of: types) else {
        throw WikiError.invalidSource("Relation \(predicate) refers to missing/empty types.")
      }
      constraints[predicate] = Constraint(from: from, to: to)
    }
    relations = constraints; revision = SourceDigest.sha256(bytes)
    if let knowledge = fields["knowledge"] {
      do {
        try Self.validateKnowledgeKeys(knowledge)
        let profile = try YAMLDecoder().decode(OntologyProfile.self, from: Yams.serialize(node: knowledge))
        knowledgeProfile = profile
        do { _ = try profile.validated(); knowledgeProfileDiagnostic = nil }
        catch { knowledgeProfileDiagnostic = error.localizedDescription }
      } catch {
        knowledgeProfile = nil
        knowledgeProfileDiagnostic = "Unsupported knowledge profile: " + error.localizedDescription
      }
    } else { knowledgeProfile = nil; knowledgeProfileDiagnostic = nil }
  }

  /// Replaces only the knowledge value. Unrelated YAML and the Markdown body retain their bytes.
  public static func replacingKnowledgeProfile(in bytes: Data, with profile: OntologyProfile) throws -> Data {
    guard bytes.count <= 65_536 else { throw WikiError.invalidSource("Ontology source exceeds 64 KiB.") }
    _ = try profile.validated()
    let previous = try Self(bytes: bytes)
    guard previous.knowledgeProfileDiagnostic == nil else {
      throw WikiError.invalidSource("An unsupported knowledge profile cannot be overwritten.")
    }
    let text = try WikiYAMLSource(bytes)
    guard text.bodyLine > 1 else { throw WikiError.invalidSource("An ontology needs YAML frontmatter.") }
    let fields = try Frontmatter.read(text.source).fields
    let encoder = JSONEncoder(); encoder.outputFormatting = [.sortedKeys]
    let encoded = String(decoding: try encoder.encode(profile), as: UTF8.self)
    let yaml = text.source.lines[1..<(text.bodyLine - 2)].map(\.text).joined(separator: "\n")
    let parser = try Yams.Parser(yaml: yaml)
    let root = try parser.singleRoot()
    let updated: Data = try withExtendedLifetime(parser) {
      guard let root, case .mapping(let mapping) = root else { throw WikiError.invalidSource("Expected ontology YAML mapping.") }
      let start = try text.offset(mapping.mark)
      let flow = start < bytes.count && bytes[start] == 123
      var result = bytes
      guard let index = mapping.firstIndex(where: { $0.key.scalar?.string == "knowledge" }) else {
        if flow {
          result.insert(contentsOf: Data(("\"knowledge\": " + encoded + ", ").utf8), at: start + 1)
        } else {
          result.insert(contentsOf: Data(("knowledge: " + encoded + text.newline).utf8),
            at: text.source.lines[text.bodyLine - 2].start)
        }
        return result
      }
      let pair = mapping[index]
      try validateKnowledgeKeys(pair.value)
      let value = try text.offset(pair.value.mark)
      let bound: Int
      if flow {
        let extent = try text.flow(start)
        bound = extent.commas.first(where: { $0 >= value }) ?? (extent.end - 1)
      } else {
        let next = mapping.index(after: index)
        if next < mapping.endIndex, let mark = mapping[next].key.mark {
          bound = text.source.lines[mark.line].start
        } else { bound = text.source.lines[text.bodyLine - 2].start }
      }
      let end = try text.valueEnd(pair.value, bound: bound)
      guard value < end, end <= bound else { throw WikiError.invalidSource("Ambiguous knowledge metadata extent.") }
      let comments = try text.comments(value..<end)
      let replacement: String
      if comments.isEmpty { replacement = encoded }
      else {
        let line = text.source.lines.last(where: { $0.start <= value })!
        let padding = String(repeating: " ", count: line.text.prefix(while: { $0 == " " }).count + 2)
        replacement = "{" + text.newline + padding + comments.joined(separator: text.newline + padding)
          + text.newline + padding + String(encoded.dropFirst().dropLast()) + text.newline + padding + "}"
      }
      result.replaceSubrange(value..<end, with: Data(replacement.utf8))
      return result
    }
    guard updated.count <= 65_536 else { throw WikiError.invalidSource("Edited ontology exceeds 64 KiB.") }
    let current = try Self(bytes: updated)
    let afterFields = try Frontmatter.read(SourceText(updated)).fields
    guard current.knowledgeProfile == profile, current.knowledgeProfileDiagnostic == nil,
      current.types == previous.types, current.relations == previous.relations,
      fields.filter({ $0.key != "knowledge" }) == afterFields.filter({ $0.key != "knowledge" }) else {
      throw WikiError.invalidSource("Knowledge metadata could not be edited without changing unrelated ontology fields.")
    }
    return updated
  }

  private static func validateKnowledgeKeys(_ knowledge: Node) throws {
    let fields = try Frontmatter.mapping(knowledge)
    guard Set(fields.keys).isSubset(of: ["schemaVersion", "profileID", "predicates"]) else {
      throw WikiError.invalidSource("Unknown knowledge profile fields are preserved but cannot be interpreted or overwritten.")
    }
    guard let declarations = fields["predicates"], case .sequence(let predicates) = declarations, predicates.count <= 128 else {
      throw WikiError.invalidSource("Knowledge predicates must be a bounded sequence.")
    }
    for predicate in predicates {
      let declaration = try Frontmatter.mapping(predicate)
      guard Set(declaration.keys).isSubset(of: ["id", "label", "aliases", "definition", "subjectKinds", "objectKinds", "rule"]) else {
        throw WikiError.invalidSource("Unknown predicate fields are preserved but cannot be interpreted or overwritten.")
      }
    }
  }
}

extension OntologyProfile {
  /// A template only. The existing source writer owns edits and approval.
  public func frontmatterSection() throws -> String {
    _ = try validated()
    let encoded = try YAMLEncoder().encode(self)
    return "knowledge:\n" + encoded.split(separator: "\n", omittingEmptySubsequences: false)
      .filter { !$0.isEmpty }.map { "  " + $0 }.joined(separator: "\n") + "\n"
  }
}
