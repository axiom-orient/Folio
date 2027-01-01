# Folio 개인 온톨로지

**같은 개념에 대해 내가 무엇을 기록했고, 어디서 읽었으며, 어떤 전제로 결론을 얻었는가?** Folio는 이 세 가지를 구분해 돌려준다. 앱과 SDK는 같은 자료함과 저장 코드를 사용한다.

## 승인 상태와 이번 조회의 차이

제안은 직접 승인한 뒤 지식 기록이 된다. 승인 사실은 이후에도 보존한다. 이번 답변에 쓸 수 있는지는 원문 판본과 정정 계보를 다시 확인한다. [검토 상태](../Vendor/KnowledgeKit/Sources/KnowledgeKitApple/WikiKnowledgeGraphQuery.swift)는 현재 원문을 확인한 `verified`와 원문 없이 작성한 `unquoted`를 구분한다. 이전 판본, 갈라진 정정, 검증된 모순, 변경·접근 실패, 미검사, 비활성 상태는 새 결론에서 분리한다. 원문 없는 생각은 개인 판단 목록에만 포함할 수 있다. [사용자 결정과 에이전트 경계](FOLIO_RUNO_IMPLEMENTATION_PLAN.md) · [검증](EVIDENCE_VERIFICATION.md)

## 독립 코어

[`FolioOntology`](../Ontology/Package.swift)는 Foundation과 CryptoKit을 사용한다. [어휘](../Ontology/Sources/FolioOntology/Vocabulary.swift)는 개념 종류와 관계의 뜻을 정하고, [명제](../Ontology/Sources/FolioOntology/Statement.swift)는 조건이 같은 긍정·부정을 비교한다. [추론기](../Ontology/Sources/FolioOntology/Reasoner.swift)는 호출자가 채택한 전제를 입력받아 [증명](../Ontology/Sources/FolioOntology/Proof.swift)을 돌려준다.

```swift
import FolioOntology

let child = OntologyNode(concept: "spaced", kind: .class)
let parent = OntologyNode(concept: "practice", kind: .class)
let profile = OntologyProfile.personal
if let predicate = profile.predicate(id: "urn:folio:predicate:subclassOf") {
  let premise = RelationPremise(assertionID: "a1", revision: "r1",
    subject: child.reference, predicateID: predicate.id, object: .node(parent.reference),
    predicateSemanticDigest: try predicate.semanticDigest(profileID: profile.profileID),
    polarity: .affirmed)
  let reasoner = Reasoner(profile: profile, nodes: [child, parent], premises: [premise])
  let answer = try reasoner.neighborhood(from: parent.reference)
  print(answer.classification.relations.first?.proof.first?.assertionID ?? "")
}
```

`revision`은 주장 판본의 식별자다. 관계 정의를 바꾸면 저장 당시의 `predicateSemanticDigest`와 비교한다. 표기만 바꿀 수 있고, 뜻이 달라진 관계는 추론에서 제외된다. 사용자 정의 관계는 직접 기록으로만 사용한다.

[설계 원칙](../AGENTS.md)에 따라 작성자·생성 모델의 출처, 파일 형식과 색인은 `FolioKnowledge`, 근거 확인과 저장은 `FolioKnowledgeApple`, 자료함 API와 기기 내 추출기는 `FolioCore`에 있다. 앱이나 다른 호스트는 이 경로로 채택·철회하고, 코어는 원문을 열거나 수정하지 않는다.

## 개념 하나 읽기

예를 들어 ‘인출 연습’을 ‘회상 연습’의 별칭으로 저장했다면 `knowledgeContext("인출 연습")`은 대표 이름과 정의를 돌려준다. 출처 없이 쓴 생각도 포함한다. 다른 분야에서 같은 이름을 쓰면 `choices`에서 뜻을 고른 뒤 같은 이름과 `conceptID`로 다시 조회한다. 확인한 범위가 불완전하면 하나만 발견해도 자동으로 고르지 않는다.

| 알고 싶은 것 | 결과 |
| --- | --- |
| 내가 정한 뜻과 다른 이름 | `concept`의 정의·분야·언어별 이름·별칭·원문 등장 위치 |
| 이 개념에 대해 쓴 생각과 인용한 주장 | `claims`의 문장·기원·조건·값·단위·판본·근거 |
| 직접 기록한 관계 | `relations`의 주어·관계 ID·목적어와 방향·부정·조건. 관계의 뜻과 상대 기록은 같은 `inventory`에서 찾는다. |
| 이 분류에 속한 하위 분류와 사례 | `classification`의 대상과 전제. 직접 분류는 `direct == true`, 상속받은 분류는 `false` |
| 판단이 엇갈린 관계 | `conflicts`의 긍정 기록과 부정 기록 |
| 계산으로 알게 된 내용 | `inferences`의 관계 정의·대상 개념·순서대로 읽을 수 있는 전제 주장 |
| 읽지 못한 범위 | `complete`와 `diagnostics`. 기록이 없다는 사실만으로 주장이 거짓이라고 판단하지 않는다. |

[이름 조회](../Vendor/KnowledgeKit/Sources/KnowledgeKitApple/WikiKnowledgeContext.swift)는 채택된 대표 이름·별칭 전체를 대소문자와 공백을 정규화해 대조한다. 자료함 크기와 관계없이 이름이 일치하는 후보를 최대 1,000건 표시한다. ID를 지정하면 해당 개념과 이름을 직접 대조한다. 선택한 대상에서 이어지는 기록은 최대 2,000건이다. 여러 파일은 순서대로 읽는다. 원문 인용은 열 때 `readKnowledgeEvidence`로 다시 확인한다.

## 자료에서 지식 만들기

1. **지식 → 더 보기 → 자료함 지식 제안 → 미완료 자료 분석**에서 시작하거나, PDF나 노트의 **개념·주장·관계 제안**을 연다. 독립된 주장 추출을 지원하기 전에 분석한 자료는 다음 분석에서 다시 읽는다. 이전 제안과 채택·거절 기록은 유지한다. 자료함별 자동 분석을 켜면 저장·가져오기 완료 후 해당 원본을 예약한다. SDK에서는 [제안 API](SWIFTPM_SDK.md#개인-지식과-관계)를 직접 호출한다.
2. [기기 내 추출기](../Sources/FolioCore/FolioOnDeviceKnowledgeSuggestions.swift)가 개념, 독립된 주장, 관계를 제안한다. 문서에 이름이나 별칭이 있는 사용자 관계를 먼저 제시한다. 근거 구절은 원본 블록에서 위치를 특정할 수 있어야 한다. 인용이 일치해도 문장이 관계를 뒷받침하는지는 따로 판단한다.
3. 원문을 보고 새 개념을 만들거나 기존 ID에 연결한다. 기존 ID만 사용하면 개념의 판본을 유지한다. 원문 위치나 별칭을 추가하려면 연결 방식을 따로 선택한다. 원문이 바뀐 뒤 같은 개념에 **원문 위치도 기록**을 선택하면, 같은 원문에서 이전 판본을 가리키는 위치만 이력으로 옮긴다. 정의에 쓰인 인용은 이 방식으로 교체하지 않는다. 주장은 해당 개념과 문장 전체를 확인한다. 관계는 양쪽 개념, 뜻, 방향, 긍정·부정과 조건을 검토해 채택한다. 같은 이름이나 동시 등장만으로 합치지 않는다.
4. [제안과 진행 위치](../Vendor/KnowledgeKit/Sources/KnowledgeKitApple/WikiKnowledgeSuggestions.swift)는 기기별로 원본 판본에 묶인다. 일부 페이지를 읽지 못했거나 한도에 도달하면 `incomplete`를 확인한다. 모델을 쓸 수 없어도 직접 작성과 조회는 가능하다.

## 직접 기록과 추론

‘간격 반복’이 ‘반복 학습’의 하위 분류이고 ‘반복 학습’이 ‘학습법’의 하위 분류라면, ‘간격 반복’의 상위 분류로 ‘학습법’을 계산한다. 두 직접 주장이 전제다. 이 결과를 새 주장으로 저장하지 않는다.

- [관계 규칙](../Ontology/Sources/FolioOntology/Reasoner.swift)은 상위 개념과 상위 분류를 각각 따라간다. 개별 대상은 소속 분류의 상위 분류를 상속한다. 관련 개념은 반대 방향으로 읽을 수 있지만 연쇄 적용하지 않는다. 지지·반론과 사용자 정의 관계는 직접 기록만 사용한다.
- [전제 선택](../Vendor/KnowledgeKit/Sources/KnowledgeKitApple/WikiKnowledgeGraphQuery.swift)은 채택된 긍정 관계에서 조건·값·단위·판본이 없고 관계 뜻과 양쪽 기록 및 원문이 유효한 경우로 제한한다. 조회는 계층을 최대 16단계까지 따라간다. 구조 검증에는 이 깊이 제한을 적용하지 않는다. 같은 결론에 대한 증명은 최대 3개를 반환한다. 부정된 구간을 우회하는 다른 증명이 있으면 작업 한도 내에서 계속 탐색한다. 조건부·부정 주장은 직접 기록으로 읽는다.
- 원문과 연결이 유효한 기록끼리 비교한다. 원문이 바뀐 반론은 재확인 대상으로 남고 현재 모순이나 추론에 영향을 주지 않는다. 같은 주어·관계·목적어에서 조건·값·단위·판본이 일치하고 긍정과 부정이 공존하면 어느 쪽도 전제로 쓰지 않는다. 대칭 관계만 양쪽 순서를 바꿔 비교한다. 자유 문장의 의미나 단위 변환까지 판정하지 않는다. 중간 결론을 명시적으로 부정한 기록이 있으면 그 결론을 거치는 추론도 건너뛴다.
- 겹치는 순환에 속한 모든 개념을 추론에서 제외한다. 두 개념이 상하 관계이면서 관련 개념으로도 기록되면 그 구간을 지나는 경로는 사용하지 않는다. 같은 전제를 공유하는 다른 경로는 유지한다.
- 개념·주장은 Markdown, 관계 정의는 `_ontology.md`, 자료는 원본 노트와 PDF에 보관한다. SQLite 색인과 지도는 다시 만들 수 있다. [채택과 복구](../Vendor/KnowledgeKit/Sources/KnowledgeKitApple/WikiKnowledgeSuggestionReview.swift)는 기존 저장 절차와 작업 ID를 사용한다. 새 관계 정의와 주장은 따로 저장하므로 중단되면 이전 결과부터 확인한다.

[원문과 저장 주장 검색](SWIFTPM_SDK.md#원문과-저장한-주장-한-번에-찾기) · [PDF와 OCR](PDF_EVIDENCE.md) · [인용 이관](OCR_CITATION_MIGRATION.md) · [JSON-LD 확인 도구](../Tools/verify_knowledge_jsonld.py)
