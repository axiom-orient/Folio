# Folio 구현 계획 · PDF와 노트에서 개인 지식 지도로

**판정**　구현할 가치가 있고 현 구조에서 가능하다. KnowledgeKit을 정본으로 유지한다. 문서에서 개념·관계 후보를 자동으로 만들고, 사용자가 인용을 보고 선택한 결과를 기존 writer로 저장한다. 지도는 채택한 관계에서 다시 만든다. 가장 먼저 전달할 결과는 PDF 한 편에서 기존 개념 하나와 새 개념 하나를 연결하고, 지도에서 그 선을 눌러 원문으로 돌아오는 흐름이다.

**기준**　2026-12-11 한국 시간. Folio `main`의 `8a56880afdb454ad6633a444bce0719c7e9eed5f`와 당시 작업 트리를 확인했다. 대상은 macOS·iOS/iPadOS 27 앱과 공통 SDK다. 아래에서 **현재**는 코드 또는 명시한 시험에서 관찰한 동작, **목표**는 다음 구현의 계약이다. 기존 미추적 `OriginalLibrary` 관련 파일 3개에 의존하지 않는다. 이 문서는 기존 온톨로지 설계의 후속 기능을 다룬다. [패키지 구성](../Package.swift) · [기존 온톨로지 계약](ONTOLOGY_IMPLEMENTATION_PLAN.md) · [SDK 계약](SWIFTPM_SDK.md)

## 1. 사용자가 끝낼 수 있어야 할 일

| 요구 | 사용자에게 보이는 결과 | 완료를 확인할 장면 |
|---|---|---|
| R1 자동 제안 | PDF·Markdown의 읽기 화면에서 원문을 선택하면 질문이나 검색어를 입력하지 않아도 개념·관계 후보가 나온다. 자료함별 자동 제안을 켜면 가져오기 또는 노트 저장이 끝난 뒤 해당 판본의 후보가 준비된다. | 빈 자료함에 첫 PDF를 넣어도 후보를 만들 수 있다. 다른 PDF의 OCR은 시작되지 않는다. |
| R2 근거 검토 | 후보에 인용, 문서명, PDF 쪽·영역 또는 노트 행, 인식 방식이 보인다. 원문 열기와 돌아오기가 같은 후보를 유지한다. | 동음이의어 두 곳과 스캔 오인식 한 곳을 원문에서 구분하고 하나만 채택한다. |
| R3 개념 식별 | 사용자가 기존 개념에 등장 근거를 연결하거나, 이름·종류·분야를 확인해 새 개념으로 저장할 수 있다. 별칭 추가는 별도 선택이다. | 기존 개념의 ID·정의·대표 이름·이전 근거는 보존되고 새 개념에는 별도 ID가 생긴다. |
| R4 관계 채택 | 두 끝점, 방향, 관계 뜻, 부정 여부, 조건과 근거를 확인한 관계 하나를 저장한다. 후보의 일부만 채택할 수도 있다. | 개념만 채택하고 닫으면 관계 수는 그대로다. 재시작 후 나머지를 채택해도 이미 저장한 개념은 하나다. |
| R5 개인 지식 지도 | 지식 홈에서 채택한 직접 관계를 탐색하고, 노드·관계·원문으로 이동한다. 조건이 있는 관계와 계산된 경로를 구분해 읽는다. | 검토 대기·제외 후보는 나타나지 않는다. 기록을 폐기하거나 원문이 바뀌면 기존 선의 상태가 갱신된다. |
| R6 JSON-LD 호환 | 같은 내보내기 파일을 RDFLib와 Oxigraph가 읽고, 직접 주장과 계산 관계에 대해 같은 질의 결과를 돌려준다. | 실제 exporter 출력 바이트로 두 파서를 실행한다. 사용자 문자열, 근거, 내보내기 범위와 기존 식별자가 보존된다. |

**대표 시나리오.** PDF 12쪽에 “간격 반복은 반복 학습의 한 방식이다”가 있고 자료함에는 `반복 학습` 분류가 있다. 검토 화면은 두 표현과 인용을 제시한다. 사용자는 `반복 학습`의 기존 ID를 선택하고 `간격 반복`을 새 분류로 저장한다. 이어서 `간격 반복 → 상위 분류 → 반복 학습`을 채택한다. 지도에서 이 선을 선택하면 저장한 주장과 12쪽을 다시 연다. 같은 이름의 다른 개념을 선택하거나 관계를 제외해도 두 개념의 편집을 강제하지 않는다.

## 2. 지금 재사용할 코드와 필요한 변경

| 경계 | 현재 확인한 동작 | 구현할 차이 |
|---|---|---|
| 입력과 근거 | `knowledgeInventory()`는 허용된 노트와 그 노트가 연결한 PDF를 찾는다. 파생 지식 노트를 건너뛴다. `knowledgeBlocks(for:)`는 Markdown 바이트 범위, PDF 쪽·영역·텍스트 해시·OCR 생산자 정보를 가진 근거를 만든다. 전체 자료 목록 생성 중 다른 첨부의 해시를 읽을 수도 있다. [원문 수집과 재검사](../Vendor/KnowledgeKit/Sources/KnowledgeKitApple/WikiKnowledgeSources.swift) · [근거 타입](../Vendor/KnowledgeKit/Sources/KnowledgeKitApple/WikiKnowledgeTypes.swift) | 선택된 문서와 정확한 원본 PDF를 식별하고 범위를 정한 후 블록을 공급한다. 한 노트에 PDF가 둘이면 어떤 원본에서 왔는지 보존한다. |
| 자동 후보 | `suggestRelations`는 이미 정한 술어에 맞는 다른 **문서**를 추천한다. `WikiKnowledgeAssertionProposer`는 주입한 모델로 질문·기존 개념 ID·근거에 묶인 텍스트 주장 초안을 만든다. 기본 생성 모델은 없다. 앱이 주입한 E5·MiniLM은 검색용이다. [문서 연결](../Vendor/KnowledgeKit/Sources/KnowledgeKitApple/WikiRelationProposals.swift) · [주장 추출 계약](../Vendor/KnowledgeKit/Sources/KnowledgeKitApple/WikiKnowledgeAssertionProposals.swift) · [앱 구성](../Apps/FolioIOSApp.swift) | 기존 두 API를 보존하고 개념 후보, 아직 ID가 없는 끝점, 관계 후보를 함께 반환하는 추출 계약을 추가한다. |
| 개념과 관계 저장 | 개념 writer는 ID·판본을 확인하고 이름과 등장 근거를 병합한다. 수동 관계 화면의 `saveKnowledgeBinaryRelation`은 `.userAuthored`, `.affirmed`를 넣는다. 모델 후보를 그대로 이 화면 경로로 넘기면 기원과 부정 정보가 바뀐다. [수동 작성](../Sources/FolioUI/WikiAppModel+Knowledge.swift) · [병합·영수증](../Vendor/KnowledgeKit/Sources/KnowledgeKitApple/WikiKnowledgeRecords.swift) | 검토된 후보 전용 변환을 공통 도메인에 추가한다. 최종 파일 쓰기와 복구는 기존 경로를 사용한다. |
| 관계의 의미 | 기본 프로필에는 6개 술어와 끝점 제약이 있다. 사용자 술어는 직접 관계만 허용한다. 그래프는 양쪽 끝점·술어 뜻·원문·판본을 확인하고 적격한 관계만 추론에 쓴다. [프로필](../Vendor/KnowledgeKit/Sources/KnowledgeKit/WikiKnowledgeGraphTypes.swift) · [쓰기 검증](../Vendor/KnowledgeKit/Sources/KnowledgeKitApple/WikiKnowledgeGraphWrites.swift) · [조회와 추론 적격성](../Vendor/KnowledgeKit/Sources/KnowledgeKitApple/WikiKnowledgeGraphQuery.swift) | 같은 검사를 지도에 재사용하되 직접 기록을 보여주는 조건과 추론에 사용하는 조건을 각각 반환한다. |
| 지도와 내보내기 | 현재 지식 상세에는 이웃·근거 경로가 있다. SQLite의 레코드·간선은 재구성 가능한 색인이다. JSON-LD는 주어·술어·목적어·조건·근거를 지닌 `Claim`을 내보낸다. [지식 상세](../Sources/FolioUI/FolioKnowledgeDetailView.swift) · [투영](../Vendor/KnowledgeKit/Sources/KnowledgeKit/WikiOntologyProjection.swift) · [내보내기](../Vendor/KnowledgeKit/Sources/KnowledgeKitApple/WikiKnowledgeGraphExport.swift) | 앱에서 직접 그래프를 조회하는 지도 뷰를 추가한다. 외부 도구는 같은 의미를 JSON-LD로 읽는다. |

## 3. 최신 자료를 반영한 기술 선택

2026년 11~12월의 연구·릴리스를 먼저 검토했다. 연구 결과는 해당 데이터와 과업에 한정한다. Apple 및 W3C 문서는 실제 플랫폼과 직렬화 계약을 정하는 기준으로 사용한다.

| 근거 | Folio에서 내리는 결정 |
|---|---|
| **NVIDIA Auto Ontology v1.4.0**, 한국 시간 12월 10일. 대화 그래프가 원래 발화와 수정·철회를 보존하고, 사후 검증과 대화 응답은 선택적으로 활성화한다. 주된 분석 대상은 구조화된 업무 데이터다. [릴리스](https://github.com/NVIDIA/auto-ontology/releases/tag/v1.4.0) | 초안 생성·원문 회수·채택을 분리한다. Folio 책·노트의 위치와 판본을 이미 아는 Swift 도메인에서 수행한다. |
| **OntologyBench**, 12월 7일 사전논문. 기업 데이터 109개 단위와 검증 질문 311개에서 사람이 검증한 온톨로지는 개선을 보였으나 자동 생성본의 유의한 개선은 관찰하지 못했다. **AutoOntologyBench**, 11월 20일 사전논문에서는 검색에 자동 온톨로지를 더해 과업 성공률이 6.1%p 올랐다. [OntologyBench](https://arxiv.org/abs/2612.10226) · [AutoOntologyBench](https://arxiv.org/abs/2611.27734) | 노드 수로 효과를 판정하지 않는다. Folio 안에서 같은 질문을 원문 검색만으로, 자동 후보를 더해서, 사람이 채택한 그래프를 더해서 각각 검증한다. |
| **VerbaOnto**, 12월 6일 사전논문. 인용·파일 해시·사람의 결정을 묶고 수정된 인용을 다시 검토한다. 보고한 문서 수정 실험은 소규모 합성 자료다. [논문](https://arxiv.org/abs/2612.09365) | 원문 판본을 후보에 묶는다. 판본이 달라지면 같은 문장을 새로 찾더라도 위치와 문맥을 다시 보여준 후 채택한다. |
| **Evidence Before Generation**, ROCLING 2026. 역사 자료에서 단순 동시 등장으로 관계를 추론할 때 원문에 없는 관계가 생기는 사례를 확인했다. [논문](https://aclanthology.org/2026.rocling-main.39/) | 같은 문단이나 군집에 나타난 사실만으로 관계를 만들지 않는다. 모델이 관계 의미를 지지하는 구절을 제시하지 못하면 개념 후보만 남긴다. |
| **Apple Foundation Models**, WWDC26 및 OS 27 업데이트. 온디바이스 모델과 구조화 생성이 제공되며 OS에 따라 모델이 갱신된다. [OS별 변경](https://developer.apple.com/documentation/updates/foundationmodels) · [구조화 생성](https://developer.apple.com/documentation/foundationmodels/generating-swift-data-structures-with-guided-generation) · [언어 확인](https://developer.apple.com/documentation/foundationmodels/supporting-languages-and-locales-with-foundation-models) | 첫 생성 구현은 앱이 주입하는 온디바이스 `SystemLanguageModel`로 한다. 입력 언어·가용성·컨텍스트 예산을 실행 시 확인하고 OS 빌드·프롬프트 버전을 평가에 기록한다. |
| **GLiNER2Swift와 다국어 가중치**는 지정한 유형·관계 추출용 비교 후보이다. **EDC**는 처음 본 관계를 추출한 후 정의하고 정규화하는 방법을 제시한다. [Swift 구현](https://github.com/MacPaw/Gliner2Swift) · [모델 카드](https://huggingface.co/fastino/gliner2.5-multi-v1) · [EDC 논문](https://aclanthology.org/2024.emnlp-main.548/) | 첫 배포의 추가 모델 의존성은 0개로 둔다. Apple 모델의 한국어 관계 정확도·기기 가용성이 기준에 못 미치면 같은 입력과 정답으로 GLiNER2Swift를 시험한다. 미등록 술어는 기존 술어 검색 후 이름·정의를 따로 검토한다. |

**타당성의 경계.** 표준 Swift로 이미 가능한 일은 원문 위치 재조회, 명시 저장, 판본 확인, 지도와 JSON-LD 생성이다. 불확실한 부분은 한국어·영어 혼용 자료에서 관계의 방향·부정·조건을 정확히 읽어 사용자의 검토 시간을 줄일 수 있는지다. 엔진 교체 결정은 9절의 대조 시험 결과에 둔다.

## 4. 자동 후보의 생성과 데이터 계약

**목표 경로**

```text
원본 저장 영수증 또는 문서 화면의 요청
  → 선택 원본과 판본 확인 → 원문 블록 공급 → 기기 내 모델 → 후보와 인용 검증
  → 기기 내 검토 목록 → 기존 개념 연결 / 새 개념 생성 / 관계 채택
  → KnowledgeKit prepare → execute → 영수증 관찰 → 지도 갱신
```

1. **실행 시점.** 자료함 옵션을 켠 뒤에는 앱의 가져오기·노트 생성·편집이 실제로 반영된 시점에 해당 원본만 예약한다. 타이핑 중인 초안이나 저장 결과가 미확정인 작업은 기다린다. 기존 문서는 읽기 화면의 ‘개념·관계 제안’으로 바로 시작한다. 같은 문서를 두 창에서 요청해도 한 번만 계산한다. 외부 편집·iCloud 판본 변경은 열린 문서나 기존 대기 항목의 판본을 재검사한다. 가져오기 완료 자체는 모델의 성공과 독립이다. [가져오기 진입점](../Sources/FolioUI/WikiAppModel+Imports.swift) · [노트 생성](../Sources/FolioUI/WikiAppModel+Documents.swift) · [자료함 수명](../Sources/FolioUI/FolioWorkspaceSession.swift)
2. **입력 범위.** 원본 `source.id`와 소유 노트의 `documentID`를 구별한다. 같은 소유 노트에 연결된 여러 자료 중 사용자가 열었거나 가져온 원본을 선택한다. 이미 검증한 블록 인덱스가 있으면 현재 판본과 대조해 재사용한다. 차가운 PDF는 페이지 단위로 추출하고 진행 위치를 남긴다. 현재 `knowledgeBlocks(for:)`는 전체 배열을 돌려주므로 iPhone에서 이를 전부 만든 뒤 잘라 쓰지 않는다. 기존 PDF 페이지 순회 및 Markdown 분할기에 원본별 진행 커서와 배치 공급 경로를 추가한다. 범위 밖 PDF, 연결되지 않은 파일, 저장된 인용·개념·주장 같은 파생 노트는 모델 입력에서 제외한다. 근거 원문이 없는 개인 노드는 연결 대상 후보로는 조회할 수 있다. [블록 추출](../Vendor/KnowledgeKit/Sources/KnowledgeKitApple/WikiKnowledgeSources.swift) · [기존 색인 사용](../Vendor/KnowledgeKit/Sources/KnowledgeKitApple/WikiKnowledgeQuery.swift)
3. **후보 생성.** 첫 패스가 인용에 나타난 개념 표현·개념 종류·관계 문장을 찾는다. 호스트가 표현별로 기존 개념의 이름·별칭·분야·종류를 검색하고 사용 가능한 술어의 정의와 허용 끝점을 찾는다. 같은 문서에 아직 등장한 적 없는 개인 개념도 조회할 수 있도록, 원문 등장 기록에 한정된 `WikiKnowledgeConceptLookup` 외에 그래프 노드 조회를 재사용한다. 필요한 경우 이 작은 후보 집합만 두 번째 패스에 전달한다. 동일 이름, 임베딩 거리, 모델 신뢰도는 정렬 근거다. 최종 ID 선택은 사용자가 한다. [기존 개념 해소](../Vendor/KnowledgeKit/Sources/KnowledgeKitApple/WikiKnowledgeConceptLookup.swift) · [노드 검색](../Vendor/KnowledgeKit/Sources/KnowledgeKitApple/WikiKnowledgeGraphQuery.swift)
4. **인용 검증.** 모델에는 배치 한정 블록 키·본문 및 허용한 개념·술어 키만 보낸다. 인용의 실제 바이트 위치는 호스트가 원본 블록의 UTF-8에서 찾는다. 동일 구절이 반복되면 앞뒤 문맥 또는 선택된 범위로 유일하게 식별해야 한다. 정규화한 문자열과 OCR 유사 일치만으로 채택하지 않는다. 블록 상대 반개구간을 기존 `WikiKnowledgeLocation`에 결속한다. PDF의 범위는 추출 표현 안의 바이트 위치다. 영역 단위 좌표만 있으면 그 영역을 보여주고 더 좁은 좌표를 꾸며내지 않는다. 페이지 인식 실패·중단·일부 처리와 ‘후보 없음’을 서로 다른 결과로 돌려준다. [근거와 PDF 표현](../Vendor/KnowledgeKit/Sources/KnowledgeKitApple/WikiKnowledgeTypes.swift) · [원문 재조회](../Vendor/KnowledgeKit/Sources/KnowledgeKitApple/WikiKnowledgeSources.swift)
5. **작업 예산.** 초기 조정값은 자료함당 생성 한 작업, 배치당 최대 8블록·후보 8개다. 모델 컨텍스트에는 스키마·입력·출력 여유를 함께 계산한다. 한도가 더 작으면 블록을 줄이고, 한 블록도 들어가지 않으면 문장 경계에서 분할해 원래 위치를 유지한다. 후보 한도로 남은 내용이 있으면 커서를 노출한다. 작업이 백그라운드로 가면 완료한 배치까지만 체크포인트를 남긴다. 모델 미설정·자산 미준비·지원하지 않는 언어는 사유와 수동 연결 동작을 표시한다. 온라인 모델로 자동 전환하지 않는다.

### 새 인터페이스의 책임

아래 이름과 필드는 목표 계약이다. 기존 공개 `proposeKnowledgeAssertions`와 MCP 명령의 입력 형식은 유지한다.

| 생산자 → 소비자 | 값과 검증 | 권한 |
|---|---|---|
| 앱/SDK → 문서 제안 서비스 | `sourceID, expectedSourceRevision, scope, cursor?`. 커서는 원본·소유 노트 판본, 블록 생산자 버전, 추출 정책에 묶는다. | 워크스페이스 접근권을 가진 세션만 원문을 연다. |
| 서비스 → 모델 어댑터 | `blocks[{key,text}], allowedNodes[{key,label,kind,domain}], allowedPredicates[{key,definition,subjectKinds,objectKinds}]`. | 파일 URL·쓰기 도구·승인 토큰은 전달하지 않는다. 원문 본문은 데이터로 취급한다. |
| 어댑터 → 검증기 | 임시 개념 키와 표현·종류, 관계의 두 끝점 키·술어·방향·극성·조건, 각 항목의 블록 키와 원문 구절. 새 술어라면 제안 이름과 뜻을 함께 낸다. | 출력에 정본 ID, 채택 상태, 원문 위치, 임의의 술어 규칙을 지정할 권한은 없다. 알 수 없는 참조·잘못된 끝점·인용 불일치를 항목별로 거절하고 종속 관계도 보류한다. |
| 검증기 → 검토 화면 | `candidateID, batchID, sourceBinding, quoteAnchors[], providerID, inputDigest, alternatives[], dependencies[], coverage`. 각 끝점이 기존 ID 또는 배치 내 임시 개념을 참조한다. | 검토 화면은 후보 표시·수정·선택을 담당한다. 후보 생성만으로 지식 레코드는 생기지 않는다. |
| 검토 화면 → 채택 서비스 | `candidateID, reviewedDigest, decisions, endpointRevisions, profileRevision, operationID`. 결정 값은 기존 개념 ID에 연결, 새 개념 생성, 보류, 제외, 관계 채택이다. | 호스트가 출처·영구 ID·실제 근거·술어 의미 해시를 구성하고 기존 도메인 writer만 호출한다. |

예를 들어 모델이 반환할 수 있는 **시험 응답**은 다음과 같다. `b1`의 입력은 1절의 원문 한 문장이다. 모델이 낸 `m1`·`m2`는 이 배치 안에서만 유효하다. 실제 저장에는 사용자가 고른 ID와 호스트가 검증한 인용을 사용한다.

```json
{
  "schemaVersion": 1,
  "concepts": [
    {"key": "m1", "surface": "간격 반복", "kind": "class", "block": "b1", "quote": "간격 반복"},
    {"key": "m2", "surface": "반복 학습", "kind": "class", "block": "b1", "quote": "반복 학습"}
  ],
  "relations": [
    {"subject": "m1", "predicate": "urn:folio:predicate:subclassOf", "object": "m2",
     "polarity": "affirmed", "conditions": [], "block": "b1",
     "quote": "간격 반복은 반복 학습의 한 방식이다."}
  ]
}
```

## 5. 검토·저장·복구 계약

**화면.** 문서 상세에는 ‘제안 N개’와 처리한 쪽·블록 범위를 둔다. 후보 카드에는 인용 한 줄, 앞뒤 문맥 열기, 위치, 기기 인식 여부를 먼저 보여준다. 개념 카드는 ‘기존 개념에 연결’, ‘새 개념’, ‘제외’를 제공한다. 기존 개념은 대표 이름·다른 이름·분야·종류를 함께 표시하고, 검색 결과가 잘렸으면 더 찾을 수 있게 한다. 관계 카드는 양 끝점의 선택, 방향 바꾸기, 술어 뜻과 조건, 인용을 한 화면에 둔다. 후보가 의존하는 개념을 제외하면 관계는 ‘대상 다시 선택’으로 남긴다. 빈 자료함·후보 없음·모델 미준비·원문 변경·권한 상실은 서로 다른 상태다. iPhone은 검토에서 원문으로 이동했다 돌아오고, 넓은 화면은 검토와 원문을 나란히 표시할 수 있다. [기존 원문 열기 흐름](../Sources/FolioUI/FolioKnowledgeQueryView.swift) · [기존 관계 입력](../Sources/FolioUI/FolioKnowledgeRelationView.swift)

**기록 단위와 보존 규칙**

| 결정 | 정본에 쓸 내용 | 충돌·호환 처리 |
|---|---|---|
| 기존 개념에 연결 | 사용자가 고른 ID에 등장 근거를 추가한다. ‘별칭으로도 저장’을 선택할 때만 해당 언어의 별칭을 추가한다. 정의로 채택하지 않은 등장은 `isDefinition=false`다. | 현 writer의 병합에 완전한 기존 정의·종류·레이블·기원 보존을 시험한다. 선택한 근거만 추가하는 패치를 만든다. 같은 인용을 다시 선택하면 기존 기록을 반환한다. |
| 새 개념 | 선택한 종류·표시명·분야, 등장 근거, 기원을 가진 레코드를 기존 `notes/` writer로 저장한다. 저장 준비 전에 영구 ID를 한 번 배정한다. | 동명·동분야만으로 동일 ID를 만들지 않는다. ‘다른 개념으로 저장’이 가능해야 한다. 후보 재시도의 ID는 최초 승인 작업에서 정한 값을 쓴다. |
| 관계 채택 | 기존 `WikiKnowledgeAssertion`의 `.binary(subject:predicateID:object:)`, 실제 극성, 조건·값·단위·판본, 지지·맥락·반박 근거를 저장한다. 문장에 대한 해석은 `.interpretation`, 문자 그대로의 구절은 `.quoted`를 사용한다. | 일반 수동 폼의 기본 긍정값을 적용하지 않는다. 기존 검증기의 근거 역할·숫자·단위 규칙을 통과해야 한다. 어떤 문장도 관계를 지지하지 않으면 관계를 보류하고 개념은 독립적으로 저장할 수 있다. |
| 새 관계 이름 | 기존 술어 뜻·방향·끝점 종류를 비교해 먼저 선택지를 제시한다. 신설을 선택하면 이름·정의·허용 끝점을 사용자에게 보여주고 호스트가 안정적인 URN을 부여한다. | 새 술어는 기존 프로필 규칙의 `directOnly`다. 등록된 술어의 의미를 덮어쓰지 않는다. 관계에 앞서 프로필 저장이 필요한 경우 아래 다단계 복구를 따른다. |

**근거와 기원의 영속화.** 기존 개념의 `mentions`는 근거 블록과 정의 여부만 담고, 같은 evidence ID를 두 번 허용하지 않는다. 한 블록의 다른 구절을 구별하려면 같은 mention 아래의 선택적인 위치 메타데이터를 확장한다. 제안 형식은 `anchors[{startUTF8,endUTF8,quoteSHA256,producerID,inputDigest}]`다. 저장된 블록과 상대 범위에서 정확한 구절을 복원한다. 키는 `(evidenceID, startUTF8, endUTF8, quoteSHA256)`로 잡고, 위치가 다른 두 등장을 모두 보존한다. 관계의 기존 citation은 evidence ID와 구절을 보유하므로, 구절이 반복되면 검토한 위치도 같은 규약으로 결속한다. 기존 레코드가 갖지 않은 필드는 선택 사항으로 읽고, 기존 화면은 블록 단위로 열 수 있다. 확장은 codec·병합·ZIP 재개방과 내보낸 JSON-LD를 외부에서 읽는 질의를 함께 시험한다. [개념 mention 제약](../Vendor/KnowledgeKit/Sources/KnowledgeKitApple/WikiKnowledgeConcepts.swift) · [레코드 필드 병합](../Vendor/KnowledgeKit/Sources/KnowledgeKitApple/WikiKnowledgeRecords.swift)

새 모델 기원 기록에는 호스트가 `.modelProposal`, `providerID`, `inputDigest`를 지정한다. 단순 기존 개념 연결은 그 개념 전체의 작성 기원을 바꾸지 않고 새 등장 근거에 제안 기원을 남긴다. 사용자의 수정값과 채택한 최종 값은 승인 미리보기에 담고 원 제안 식별자를 보존한다. 모델은 채택자나 `reviewedAt`을 정할 수 없다. OCR 인용은 모델 문구, 실제 인식 텍스트, 사용자 해석을 구별해 보여주며 사용자가 채택한 뒤에도 `ocrUnreviewed` 생산자 메타데이터를 유지한다. 원문에서 이를 확인할 수 없으면 후보 상태를 유지한다. [기원 타입](../Vendor/KnowledgeKit/Sources/KnowledgeKit/WikiKnowledgeGraphTypes.swift) · [문장·인용 검증](../Vendor/KnowledgeKit/Sources/KnowledgeKitApple/WikiKnowledgeAssertions.swift)

**상태 소유권.** 원문·프로필·채택 레코드는 자료함에 있다. 처리 커서·후보·제외·승인 절차는 기기의 자료함별 로컬 상태에 둔다. 앱과 SDK가 같은 writer를 호출하도록 도메인 서비스 한 곳에서 후보 수명과 바인딩을 관리한다. SwiftUI 뷰는 선택 중인 카드·창별 내비게이션을 소유한다. 새 SQLite 그래프 DB나 동기화되는 두 번째 지식 저장소는 필요하지 않다. 로컬 후보가 삭제되어도 채택 기록과 그 인용은 열려야 한다. 대기 후보는 원문 ZIP·JSON-LD·Spotlight에 포함하지 않는다. [자료함 상태 경계](../Vendor/KnowledgeKit/Sources/KnowledgeKitApple/WikiWorkspace.swift) · [기존 초안 범위](../Sources/FolioUI/FolioDraftRepository.swift)

로컬 상태의 구현 단위는 자료함 범위별 후보·배치 메타데이터와 단계별 operation ID다. 다른 창과 재시작에서 같은 항목을 선택할 수 있도록 기존 로컬 파일 조정·판본 비교 방식으로 상태를 갱신한다. 원문 전문·프롬프트·모델의 자유서술은 지속 로그에 남기지 않는다. 재개 시 인용은 결속된 원문에서 다시 읽는다. 보류 작업은 원문이 오프라인이면 기다리고, 완료한 처리 커서와 미확정 쓰기 영수증은 독립적으로 복구한다.

**중복과 상태 전이.** 요청 키는 자료함 접근 범위·원본 및 소유 노트 판본·추출기 및 정책 버전으로 구성한다. 배치 키에는 블록 키와 순서를 더하고, 후보 지문에는 검증된 인용 위치·끝점 후보의 정규 표현·관계·극성·조건을 넣는다. 실행 중 모델이 임의 배정한 임시 키와 배열 순번은 재생성 시 중복 판정에 쓰지 않는다. 저장 명령의 멱등성은 별도로 승인 ID·고정된 대상 ID·단계별 operation ID로 관리한다. 동일 판본의 제외 후보는 다시 노출하지 않는다. 새 판본의 후보는 새 근거를 보여준다.

| 시점 | 필수 행동 | 사용자 결과 |
|---|---|---|
| 생성·검토 | `queued → extracting → reviewable`. 후보·제외 결정은 로컬에만 쓴다. 취소하면 미완성 배치를 폐기하고 검증한 배치와 다음 커서를 보존한다. 모델 호출이 실제 종료될 때까지 슬롯을 재사용하지 않는다. | 자료함을 다시 열면 완료 범위와 남은 후보를 알 수 있다. |
| 채택 준비 | `reviewable → preparing`. 먼저 승인 의도·고정 ID·단계별 작업 ID를 기록한다. 원문·양 끝점·프로필·술어 의미와 승인한 내용을 비교한다. 범위를 벗어나면 `needsReview`로 되돌린다. | 오래된 미리보기로 저장되지 않는다. |
| 다단계 저장 | 선택한 개념 생성/연결 → 필요 시 프로필 → 관계 순서다. 각 커밋의 영수증을 관찰한 뒤 다음 단계로 간다. 앞 단계가 바꾼 끝점 판본은 해당 영수증의 결과와 일치할 때만 다음 단계에 바인딩한다. 관계 쓰기 전 현재 끝점으로 그래프 사전 검증을 수행하고 프로필 저장 뒤 다시 검사한다. | 성공한 개념·프로필과 보류된 관계를 각각 표시한다. 관계 실패로 다른 단계의 사용자 기록을 삭제하지 않는다. |
| 응답 유실·충돌 | 재시작하면 최초 operation ID의 영수증과 원문 관찰부터 한다. `committed`는 결과를 재사용하고, 미반영이 확인되면 기존 대상 ID에 대해 새 준비를 한다. `uncertain` 또는 원문만 관찰된 상태는 자동 재실행하지 않는다. 접근 철회·기기 잠금·자료함 전환 뒤 이전 작업이 화면이나 새 자료함에 결과를 싣지 못하도록 세션 세대를 확인한다. | 같은 요청을 두 번 누르거나 앱이 중단돼도 한 관계만 저장된다. 외부 편집·다른 기기의 충돌은 재검토할 수 있다. |

기존 끝점에 등장 근거 하나만 추가해도 파일 판본은 달라질 수 있다. 과거 관계의 끝점 바인딩이 만료되면 지도는 해당 연결을 ‘다시 확인 필요’로 돌린다. 이 기능을 위해 다른 주장의 옛 바인딩을 자동 재서명하지 않는다. 동시에 서로 다른 기기가 독립적으로 만든 동명의 개념은 기존 충돌·검토 흐름에 남긴다. [그래프 바인딩](../Vendor/KnowledgeKit/Sources/KnowledgeKitApple/WikiKnowledgeGraphWrites.swift) · [영수증 우선 복구 테스트](../Tests/FolioCoreTests/FolioKnowledgeToolsTests.swift)

## 6. 채택한 관계로 만드는 개인 지식 지도

**조회 계약.** 목표 API `knowledgeMapPage(scope:focus:filters:cursor:limit:)`는 노드의 안정 ID·종류·표시명, 관계 주장의 ID·판본·양 끝점·술어·방향·극성·조건·근거 상태, 조회 시점의 지문·완전성·다음 커서를 반환한다. 기본 범위는 개인 자료함이다. 문서별 보기는 기존 문서 범위 규칙을 적용하고 다른 자료함으로 확장하지 않는다. 점을 그리기 위해 원문 전체나 PDF 이미지를 메모리에 유지하지 않는다. 후보나 SQLite에 남은 낡은 행만으로 선을 추가할 수 없다.

| 항목 | 지도 표시와 계산 규칙 |
|---|---|
| 직접 채택한 일반 관계 | 기본 선 하나를 주장 ID에 연결한다. 기존 수동 작성과 이번 기능으로 채택한 기록을 모두 읽는다. 인용이 없는 개인 작성은 ‘내 기록’, 근거가 있는 주장은 ‘원문’ 진입점을 제공한다. 같은 두 노드의 서로 다른 주장은 개수로 접어도 개별 근거를 열 수 있어야 한다. |
| 조건·부정·값이 있는 관계 | 현재이고 유효한 직접 주장은 조건·부정 표식을 붙여 구분한다. 긍정·무조건인 연결로 집계하거나 추론하지 않는다. 값이 목적어인 주장은 상세 속성으로 표시한다. 화면 배치를 위해 가짜 개념을 만들지 않는다. |
| 계산 관계 | ‘계산된 연결’ 보기에서 점선과 전제 주장 목록을 제공한다. 기존 규칙 엔진의 판정을 쓰고 직접 간선 수·허브 순위에 중복 집계하지 않는다. `related`의 역방향 표시도 두 번째 독립 주장으로 집계하지 않는다. |
| 변경·폐기·불완전 | 삭제·폐기·끊긴 끝점·만료된 근거·충돌 분기는 기본 유효 선에서 제외하고 진단 수와 재검토 경로를 제공한다. 일부만 읽었을 때는 범위·커서와 ‘일부 표시’를 제공한다. 결과가 없다는 이유로 어떤 관계도 존재하지 않는다고 표시하지 않는다. |

**화면과 규모.** 지식 홈에 ‘지도’를 추가한다. 자료함 전체는 연결 묶음 또는 탐색 가능한 첫 페이지로 열고 검색·필터·더 보기로 다른 묶음과 고립 개념에도 도달하게 한다. 노드를 선택하면 1단계 주변을 우선 배치하고 2단계로 펼친다. 관계를 누르면 직접 주장 → 인용, 또는 계산 관계 → 전제 주장 → 인용으로 이동한다. iPhone은 노드 선택 후 시트를, 넓은 화면은 상세 패널을 사용한다. VoiceOver에는 같은 데이터에서 만든 노드·관계 목록과 이동 버튼을 제공한다. 색 외에도 선 모양·라벨로 의미를 전달하고 ‘동작 줄이기’에서는 정적 배치를 사용한다. [기존 지식 홈](../Sources/FolioUI/FolioKnowledgeHomeView.swift) · [전제·원문 상세](../Sources/FolioUI/FolioKnowledgeDetailView.swift)

첫 배포는 SwiftUI와 기존 인접 목록으로 구현한다. **초기 화면 예산 제안**은 60노드·120개 직접 간선으로, 더 있는 경우 건수와 페이지 탐색을 표시한다. 필터·원문·그래프 지문이 바뀌면 이전 커서를 폐기한다. 레이아웃 좌표는 재생성 가능한 캐시로 두고 레코드에 쓰지 않는다. 실제 기기에서 배치·탐색 성능이 부족하면 Grape를 같은 데이터 계약 뒤에서 비교한다. 전체 자료함의 군집·중심성을 제품 질문으로 추가할 때만 swift-graphs를 평가한다. 일부 페이지만 본 상태에서 전역 순위를 표시하지 않는다. [Grape](https://github.com/li3zhen1/Grape) · [swift-graphs](https://github.com/tevelee/swift-graphs/blob/0.4.0/README.md)

## 7. JSON-LD 호환 수정과 회귀 검사

**재현과 수정 후보를 검증했다.** 이전 Mac 시험에서 실제 exporter의 `includeDerived: true` 출력은 RDFLib 7.6.0에서 222개 트리플로 읽혔고 PyOxigraph 0.5.14는 버전 값을 거부했다. 이번 계획 작성 시 같은 자료를 읽어 Swift Foundation의 기존 정렬·출력 옵션으로 재직렬화했다. 다른 필드는 그대로 두고 컨텍스트의 `@version`에 넣는 숫자 타입만 바꿨다. [현재 exporter](../Vendor/KnowledgeKit/Sources/KnowledgeKitApple/WikiKnowledgeGraphExport.swift) · [시험 데이터 구성](../Tests/FolioKnowledgeTests/KnowledgeGraphExportTests.swift) · [W3C 처리 규칙](https://www.w3.org/TR/json-ld11-api/#context-processing-algorithm)

| Swift가 받는 값 | 실제 JSON 숫자 | 독립 소비자 결과 |
|---|---|---|
| 기존 `Double` 값 `1.1` | `1.1000000000000001` | PyOxigraph 원본 로드 실패. RDFLib는 원본 로드 성공. |
| `NSDecimalNumber(string: "1.1")` | `1.1` | PyOxigraph에서 222개 로드. RDFLib에서 원본과 수정 후보의 222개 트리플이 빈 노드 이름 차이를 허용해도 동형임을 확인. |

**구현 지점.** `GraphJSONLD.context`의 버전 값만 정확한 십진수로 공급한다. 직렬화된 본문 전체의 문자열 치환은 인용에도 영향을 줄 수 있다. 출력에는 문자열 `"1.1"` 대신 숫자 `1.1`이 들어가야 한다. 워크스페이스별 IRI, 직접 주장·계산 관계 리소스, 근거 생략 진단, 범위·크기 제한을 유지한다. 새 바이트로 계산하는 export 파일 지문은 달라질 수 있다. 원문 레코드 ID나 판본을 바꾸는 마이그레이션은 필요하지 않다. 이전에 저장한 파일의 복구 방법은 같은 자료함에서 다시 내보내는 것이다. [JSON-LD 1.1](https://www.w3.org/TR/json-ld11/) · [PyOxigraph 고정 버전](https://pypi.org/project/pyoxigraph/0.5.14/)

**제품 회귀 시험.** 실제 `exportKnowledgeGraphJSONLD`가 만든 바이트를 임시 파일로 전달하는 테스트 출구를 기존 export fixture에 추가한다. 호스트에서 숫자를 고쳐준 뒤 검증하면 회귀를 놓친다. 같은 파일을 두 엔진에서 파싱하고 다음 SPARQL의 결과 집합을 비교한다. 작은 기존 fixture에서 기대하는 값은 직접 `a → b`, `b → c`, 계산 `a → c`다. IRI의 마지막 글자만 비교하지 말고 fixture의 `workspaceID`로 만든 전체 IRI, 리소스 종류, 전제 주장 ID를 확인한다. 기존 fixture에서 222는 관찰값이다. 향후 정당한 메타데이터 추가를 막는 전역 트리플 수 계약으로 고정하지 않는다.

```sparql
PREFIX f: <urn:folio:export:v1:>
PREFIX skos: <http://www.w3.org/2004/02/skos/core#>
SELECT DISTINCT ?kind ?subject ?object WHERE {
  VALUES ?kind { f:Claim f:DerivedRelation }
  ?record a ?kind ;
          f:subject ?subject ;
          f:predicate ?predicate ;
          f:object ?object .
  ?predicate f:correspondingPredicate skos:broader .
}
```

검증 하네스는 CI의 임시 디렉터리에 생산한 동일 파일을 RDFLib의 `Graph.parse(format="json-ld")`와 PyOxigraph의 `Store.load(format=RdfFormat.JSON_LD)`에 각각 전달한다. 원본·수정 샘플의 RDFLib 그래프는 `rdflib.compare.isomorphic`으로 비교한다. 파서가 부여하는 빈 노드 ID와 출력 순서는 비교 키에서 제외한다. fixture의 자원 IRI와 근거가 끊기지 않는지는 별도 assertion으로 검사한다. 외부 파서는 테스트 의존성이다.

대조 fixture에는 원문 인용에 `1.1000000000000001`이라는 문자열을 일부러 넣어 보존을 검사한다. `includeDerived=false`에서는 계산 관계가 없어야 한다. 만료된 인용은 원문 노출 없이 생략 진단에 남고, 새 제안은 채택 후에만 출력된다. `?s skos:broader ?o`를 직접 질의했을 때 무조건적 트리플이 새로 생기지 않아야 한다. CI의 고정 기준은 RDFLib 7.6.0·PyOxigraph 0.5.14로 하고, 새 버전은 별도 호환 행에서 확인한다.

## 8. 작업 순서와 변경 지점

| 순서 | 구현 결과와 주요 변경 위치 | 다음 단계에 전달할 증거 |
|---|---|---|
| 1 · 독립 수정 R6 | `WikiKnowledgeGraphExport.swift`의 버전 숫자를 수정하고 `KnowledgeGraphExportTests`와 외부 두 파서 회귀를 추가한다. | 원본 실패, 제품 출력 수정 후 성공, 질의와 데이터 보존 결과. 다른 기능에 앞서 별도 배포 가능하다. |
| 2 · 입력·후보 R1/R2 | `FolioKnowledgeApple`에 원본별 블록 공급, 후보 DTO·검증기·제안 서비스를 둔다. `FolioCore/FolioSession`에서 접근·취소 경계를 적용한다. 모델 대역과 고정 PDF·노트로 먼저 검증한다. | 빈 자료함에서도 후보가 나오고 미채택 상태에서 정본 파일 해시가 모두 같은 시험. |
| 3 · 실제 자동 생성 R1 | 온디바이스 어댑터를 선택형 SwiftPM 타깃으로 구성한다. 앱이 모델을 주입하고 코어는 모델 의존 없이 유지한다. iOS 앱·Mac 앱·개발용 Mac 패키지 및 Xcode 제품 연결을 각각 점검한다. `WikiAppModel+Imports`, `WikiAppModel+Documents`에서 성공한 입력 이벤트를 연결한다. | 지원 기기에서 한국어 PDF와 노트 각 1개 이상을 실제 모델로 처리한 기록. 사용 불가 기기의 명시적 상태. [iOS 앱](../Apps/FolioIOSApp.swift) · [Mac 앱](../MacApp/Sources/FolioMac/FolioMacApp.swift) · [Mac 패키지](../MacApp/Package.swift) |
| 4 · 검토·채택 R2, R3, R4 | `FolioUI`에 후보 목록과 근거 검토를 연결한다. `FolioKnowledgeApple`의 개념·주장 writer에 검토된 모델 후보 입력을 붙인다. 로컬 작업 기록과 파일 영수증의 단계별 복구를 통합한다. | 기존 개념 연결 및 새 분류 생성, 양 끝점 관계 채택, 중단·재시도·원문 변경·제외 시나리오. |
| 5 · 지도 R5 | `WikiKnowledgeGraphQuery`에 직접 주장용 페이지 조회를 추가한다. SDK와 앱이 같은 조회를 사용한다. `FolioKnowledgeHomeView`에서 지도, `FolioKnowledgeDetailView`에서 기존 상세·원문으로 연결한다. | 기존 자료함과 신규 후보로 만든 자료함에서 같은 직접 관계 의미를 제공. 두 기기 크기·VoiceOver·부분 조회 확인. 단계 4와 병행해 기존 채택 데이터로 구현할 수 있다. |
| 6 · 통합 측정 R1–R6 | 고정 모델·파서 버전과 익명 시험 자료로 9절을 수행한다. 모델·OS·기기·언어·자료 종류별 결과와 남은 제한을 기록한다. | 사용자 과업, 오류·복구, 실제 모델 품질, 실기기 성능, JSON-LD 두 엔진 결과를 각각 재현할 수 있는 기록. |

기능을 끄면 자동 예약과 생성 작업을 중단하고 로컬 후보만 정리할 수 있다. 채택된 개념·주장·프로필은 기존 앱에서 열고 편집·폐기한다. 구버전 자료함은 기존 레코드만으로도 지도를 열 수 있어야 한다. 새 필드를 모르는 앱이 레코드를 다시 쓸 때 근거가 보존되는지 호환 fixture로 확인한 뒤 쓰기 호환 범위를 명시한다.

## 9. 검증과 출시 판정

| 시험 | 입력과 실행 | 통과 기준 |
|---|---|---|
| A · 추출 범위·인용 | 한국어 Markdown의 조합형 한글·반복 구절·CRLF, 텍스트 PDF, 스캔, 표·각주, 두 PDF가 연결된 한 노트, 읽기 실패 페이지, 파생 노트. 근거 ID 위조·방향 반전·문서 안의 명령문도 포함한다. | 인용은 허용 블록의 정확한 구절·위치로 열린다. 반복이 모호하면 보류한다. 다른 원본의 OCR·모델 전송·쓰기 0건. 인식 실패는 부분 처리로 노출한다. |
| B · 병합/생성 | 같은 이름의 다른 분야·다른 종류, 한영 약칭, 인용 없는 기존 개인 개념, 같은 블록 안의 두 등장, 별칭 제외, 기존 정의가 있는 v1/v2 레코드. | 자동 병합 0건. 사용자가 고른 ID만 갱신하고 정의·레이블·기원을 보존한다. 새 개념은 별도 ID를 갖고 재시도 후 한 번만 생성된다. |
| C · 관계의 의미 | `class → subclassOf → class`, `individual → instanceOf → class`, 조건부·부정 주장, 근거 없는 동시 등장, 잘못된 끝점·순환·변경된 술어, 직접 작성한 기존 관계. | 검토 전 쓰기 0건. 기존 규칙과 충돌하는 저장은 실패한다. 조건·부정·숫자·단위와 기원이 원문 및 영수증과 일치한다. 무근거 관계는 채택할 수 없다. |
| D · 복구/동시성 | 각 개념·프로필·관계 커밋 직전과 직후에 중단한다. 응답 유실, 두 창의 동시 채택, 외부 편집, 자료함 이동·잠금, SQLite 재구축과 ZIP 복원을 수행한다. | 확정된 단계는 재사용하고 미확정 단계는 관찰한다. 중복 레코드·묵시적 재승인 0건. 독립 편집을 덮어쓰지 않는다. 원문이 바뀐 후보는 승인 전에 다시 연다. |
| E · 지도 | 검토 중·제외·채택·폐기 노드, 같은 끝점의 여러 주장, 근거 변경, 고립 노드, 양방향 표시, 조건부 및 계산된 관계, 페이지 경계를 함께 넣는다. | 지도·목록·상세의 ID와 건수가 같은 필터에서 일치한다. 직접 관계만 기본 집계한다. 커서 변경·불완전 범위를 표시하고, 키보드·VoiceOver만으로도 동일 주장을 열 수 있다. |
| F · JSON-LD | 7절의 실제 exporter 출력, 직접/계산 전환, 서로 다른 자료함 두 개, 만료된 인용과 문자열 보존 검사를 실행한다. | 두 엔진 모두 원본 출력 파일을 읽고 같은 기대 IRI·관계·근거 상태를 반환한다. 자료함 사이의 ID 충돌이나 후보 유출이 없다. |

**실행 위치.** 도메인은 기존 [Knowledge 테스트](../Tests/FolioKnowledgeTests), 공개 SDK는 [Core 테스트](../Tests/FolioCoreTests), 검토·복구는 [UI 테스트](../Tests/FolioUITests), iOS 조작은 [기기 UI 테스트](../FolioDeviceUITests)에 둔다. 예를 들어 현행 회귀 기준은 아래 명령으로 실행하고, 목표 테스트가 추가되면 해당 suite를 같은 필터에 포함한다. 실기기 OCR·모델·접근성 검사는 Mac unit test와 독립적으로 기록한다.

```sh
swift test --filter 'KnowledgeGraphExportTests|KnowledgeGraphRulesTests|PersonalKnowledgeWorkflowTests|KnowledgeAssertionModelTests|FolioKnowledgeToolsTests'
```

**모델 품질과 제품 효과.** 초기 시험 설계는 최소 60개 자료를 노트·텍스트 PDF·스캔 PDF 각 20개로 나눈다. 한국어와 한영 혼용, 같은 표기의 다른 뜻, 빈 결과 문서를 포함한다. 같은 책·판본이 개발과 평가 양쪽에 들어가지 않게 원본 단위로 분리한다. 모델 출력 전에 평가자가 개념 등장·기존 ID 또는 신규 판정·관계 양 끝점과 방향·조건·구절을 기록한다. 의견이 다른 사례는 별도 표시한다. 승인율 하나로 정확도를 추정하지 않는다.

- 개념은 정확한 등장 범위의 정밀도·재현율과 기존 ID 선택 정확도, 관계는 양 끝점·술어·방향·극성·조건을 모두 포함한 정밀도·재현율로 잰다. **인용 문자열 일치**와 **그 인용이 실제 주장을 지지하는 비율**을 따로 보고한다. 중복 제안/문서와 잘못된 동일인·동일 개념 병합 수도 기록한다.
- 자료함별로 평가 전에 질문과 허용 답·근거를 고정한다. 예를 들면 “두 노트에서 같은 개념을 가리킨 표현은 무엇인가”, “이 분류에 속하는 사례의 원문은 어디인가”, “이 효과에 단서를 붙인 주장은 어느 자료에 있는가”다. 원문 검색, 실험용 미검토 후보, 채택한 그래프의 세 조건에서 답의 정확도·근거 도달률·모를 때 보류한 비율을 비교한다. 실험용 미검토 결과는 운영 지식 지도에 게시하지 않는다.
- 같은 사용자 과업에서 수동 연결과 제안 검토의 **정확하게 채택한 관계 1개당 총시간**을 비교한다. 제안 거절·수정·원문 확인 시간도 포함한다. 보류한 문서까지 집계해 후보를 거의 만들지 않는 모델이 좋은 점수를 받지 않게 한다.
- **초기 출시 판단값 제안**은 평가용 문서에서 관계 정밀도 85% 이상, 인용의 의미 지지율 90% 이상, 수동 대비 중앙 작업시간 20% 이상 감소다. 평가 문서·관계 개수와 95% 신뢰구간, 자료 종류별 값을 함께 보고한다. 동의 없는 병합·쓰기, 만료된 근거 승인 같은 계약 위반은 한 건도 허용하지 않는다. 임계값은 제품 목표로 제시한 값이며 Folio에서 얻은 실측값은 아직 없다.
- 대상 iPhone과 Apple Silicon Mac에서 같은 자료의 첫 후보까지 시간, 페이지당 OCR·추론 시간, 취소 지연, 최고 메모리, 지도 첫 표시·탐색 P95를 기록한다. 기종·OS·모델 가용성·콜드/웜을 분리한다. 긴 PDF가 앱 메모리 종료를 일으키거나 대기 중인 편집을 막으면 배치·지도 예산을 줄여 재검사한다. 한국어 관계 품질이 목표를 밑돌면 후보 유형·자료별 결과로 모델 교체 여부를 판단한다.

**완료의 의미.** 사용자가 한 PDF와 한 노트에서 각자 제안된 개념을 기존/신규로 구분해 채택하고, 관계 하나를 저장하고, 재실행 뒤 지도에서 원문까지 왕복해야 한다. 여기에 실제 제품 출력의 두 RDF 엔진 회귀, 변경·취소 복구와 기기 측정 결과가 있어야 구현 완료로 판정한다. 이번에 확인한 것은 현 구조의 타당성과 JSON-LD 수정 후보의 효과이며, 자동 추출 품질·새 화면·기기 성능은 이 명세에 따른 구현 후 측정 대상이다.

## 구현에서 확정한 동작

- 인용의 선택 위치는 기존 `WikiKnowledgeEvidence`의 더 좁은 바이트 범위와 PDF 좌표로 저장한다. 같은 블록 안의 다른 위치는 서로 다른 evidence ID를 갖는다. 기존 개념의 등장 근거에 붙은 모델 기원은 선택 필드로 읽는다. [근거 읽기](../Vendor/KnowledgeKit/Sources/KnowledgeKitApple/WikiKnowledgeSources.swift)
- 원문 범위는 PDF 한 쪽 또는 Markdown 한 섹션에서 가져온다. 모델에는 한 번에 최대 두 블록을 보낸다. 완료한 배치·제외·채택 상태는 자료함별 기기 상태에 기록한다. 자동 분석은 앱에서 해당 저장을 확인한 뒤 시작한다. 중단한 자료는 문서의 ‘계속 찾기’에서 재개한다. [생성과 체크포인트](../Vendor/KnowledgeKit/Sources/KnowledgeKitApple/WikiKnowledgeSuggestions.swift)
- 모델이 제안한 종류와 관계 정의가 다르면 검토 화면에서 실제 끝점의 종류를 확인한다. 검토자는 관계 방향·극성·조건을 원문과 대조해 고칠 수 있다. 종류 제약·원문·판본 검사는 기존 writer에서 적용한다. [채택](../Vendor/KnowledgeKit/Sources/KnowledgeKitApple/WikiKnowledgeSuggestionReview.swift)
- 지도는 현재의 채택 관계와 그 주장 상세를 연결한다. 선택한 개념의 계산 관계는 전제 목록으로 열 수 있다. 처음에는 12개 노드를 표시하고 검색·페이지·국소 탐색으로 범위를 넓힌다. [지도 화면](../Sources/FolioUI/FolioKnowledgeMapView.swift)

실제 JSON-LD 출력은 Mac에서 아래 명령으로 확인할 수 있다. RDFLib 7.6.0과 PyOxigraph 0.5.14는 검증용 Python 환경에 설치한다. [검증 도구](../Tools/verify_knowledge_jsonld.py)

```sh
export DEVELOPER_DIR=/Applications/Xcode.app/Contents/Developer
folio_export_fixture="$(mktemp -d)/folio.jsonld"
FOLIO_JSONLD_TEST_OUTPUT="$folio_export_fixture" swift test --filter KnowledgeGraphExportTests
python3 Tools/verify_knowledge_jsonld.py "$folio_export_fixture"
```
