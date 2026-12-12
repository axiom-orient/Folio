import FolioOntology
import Foundation
import Testing
import FolioKnowledge

struct OntologyProfileTests {
  @Test(arguments: [false, true]) func ontologyPatchPreservesUnrelatedBytesAndRejectsUnknownMeaning(flow: Bool) throws {
    let profile = OntologyProfile.personal
    let initial: String
    if flow {
      initial = "---\r\n{kind: ontology, types: {}, relations: {}, extra: 'keep me'} # root comment\r\n---\r\n# Body\r\n사용자 원문\r\n"
    } else {
      let knowledge = try profile.frontmatterSection().replacingOccurrences(of: "knowledge:\n", with: "knowledge:\n  # retained profile comment\n")
      initial = ("---\nkind: ontology\ntypes: {}\nrelations: {}\nextra: 'keep me' # unchanged\n" + knowledge
        + "---\n# Body\n사용자 원문\n").replacingOccurrences(of: "\n", with: "\r\n")
    }
    let custom = PredicateDefinition(id: "urn:mine:uses", label: "활용한다",
      definition: "이 개념을 개인 대상에서 활용한다.", subjectKinds: [.concept], objectKinds: [.individual])
    let updatedProfile = OntologyProfile(predicates: profile.predicates + [custom])
    let updated = try WikiOntology.replacingKnowledgeProfile(in: Data(initial.utf8), with: updatedProfile)
    let text = String(decoding: updated, as: UTF8.self)
    #expect(try WikiOntology(bytes: updated).knowledgeProfile == updatedProfile)
    #expect(text.hasSuffix("---\r\n# Body\r\n사용자 원문\r\n"))
    #expect(text.contains("extra: 'keep me'"))
    #expect(text.contains(flow ? "# root comment" : "# unchanged"))
    if !flow { #expect(text.contains("# retained profile comment")) }
    let unknown = Data("---\nkind: ontology\ntypes: {}\nrelations: {}\nknowledge: {schemaVersion: 9, profileID: future, predicates: []}\n---\nkeep\n".utf8)
    let old = try WikiOntology(bytes: unknown)
    #expect(old.knowledgeProfileDiagnostic != nil)
    #expect(old.types.isEmpty)
    #expect(throws: WikiError.self) { try WikiOntology.replacingKnowledgeProfile(in: unknown, with: profile) }
  }
}
