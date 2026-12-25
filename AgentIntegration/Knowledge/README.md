# ASK에서 찾은 원문을 Folio와 PKS에서 검토하기

이 문서는 ASK 선택 패키지에 관한 안내다. [iOS의 근거 질문](../../docs/FOLIO_RUNO_IMPLEMENTATION_PLAN.md)은 Runo의 FolioReadingAgent를 사용하며 ASK·AMA 없이 동작하도록 분리했다. Folio 루트 SDK와 기본 MCP 도구 목록은 유지한다. 현재 매니페스트는 같은 상위 작업공간에 있는 `repoGithub/{Folio,runo}`, `repoAgent/{AMA,AMANeedle}` 체크아웃을 사용한다. Folio만 배포할 때 이 선택 패키지는 독립적으로 해석되지 않는다. 원문 연결에는 Runo 안의 PageIndex·EvidenceIndex가 필요하다. 독립 ASK에는 같은 `ASKEvidenceGroundedHit` 계약이 없다.

| 쓰는 기능 | 추가할 제품 | 호출과 경계 |
|---|---|---|
| 이미 받은 스냅숏 대조 | [KnowledgeCitations](Package.swift) | `SourceBinding`에 허가된 ASK 원천·Folio 자료함·문서·상대 경로를 고정한다. `LineSelection`으로 같은 절의 Markdown 원문 1~80행을 고른다. `LinkedCitation`은 실제 바이트와 두 색인 결과를 대조한다. |
| 현재 인용 열기 | [KnowledgeWorkspace](Sources/KnowledgeWorkspace/KnowledgeReader.swift) | 호스트의 `authorize`는 사용자·자료함·문서·범위·목적·만료를 검사하고, 허용하지 않은 요청에는 오류를 던진다. `read`는 활성 색인과 Folio 원문을 확인한다. 별도 ASK 원문 경로도 검사하려면 `readGrounded`와 `authorizeIndex`가 필요하다. |
| 로컬 후보 선별과 추출 | [ReadingList·KnowledgeByText·KnowledgeByVector·KnowledgeExtraction](../KnowledgeSelection/Package.swift) | `ReadingList`에 허용한 목록과 그 판본을 준다. 문자열 선택과 벡터 검색 중 필요한 것만 연결한다. `LocalClaimProvider`에 호스트가 보유한 모델과 판본을 전달한다. 외부 모델로 자동 전환하지 않는다. |
| 초안과 승인 | [KnowledgeDrafts](Sources/KnowledgeDrafts/SelectedDraft.swift) · [KnowledgeAdoption](Sources/KnowledgeAdoption/Adoption.swift) | `DraftSession.proposals`가 선택 안의 완전한 블록만 추출기에 보낸다. `Adoption.prepare` 전에 UUID를 보존하고 준비 기록을 허용한다. `apply` 직전 사용자가 원문과 실제 저장문을 확인한다. 취소·유실 후 같은 UUID로 `inspectAdoption`·`inspectAssertion`·`reviewAdoption`을 조회한다. |
| 한 구절을 읽는 에이전트 | [CitationTool·KnowledgeAgent](../../../runo/Agent/RunoPackage/Packages/KnowledgeAgent/Package.swift) | `PrivateReadingAgent`는 기기 모델 연결, 세션 저장소, 승인 필수 읽기 도구 1개를 받는다. 호스트가 선택한 근거 ID·판본·본문과 권한을 다시 검사하는 읽기 함수를 제공한다. 새 계정 생성과 기존 계정 재개를 구분한다. 질문·세션 보관은 호스트 정책을 따른다. |
| 번호로 고른 구절 열기 | [PassageCommands](../PassageCommands/Package.swift) | 사용자가 공개를 허용한 이름 1~32개를 넘긴다. 선택기가 반환한 명령을 원래 메뉴에 대조하고, 승인 후 원문을 다시 읽는다. |

## 문서 전체 검토

`.refreshWorkspace`는 다른 문서 스캔과 로컬 색인 갱신을 포함한다. 문서 내보내기, 채택 준비, 적용에서 각 동작의 목적과 함께 확인한다. 구절 하나만 허용받았다면 이 경로를 사용하지 않는다. 승인 콜백은 신뢰하는 화면에서만 제공한다. 준비 단계에서 이미 작업 메타데이터가 생길 수 있다. 적용 후 권한이 바뀌었을 때 `inspectOperation`으로 분기하고 새 ID를 발급해 다시 쓰지 않는다.

1. `prepareDocumentReview`가 개인 기록·파생 관계를 제외한 문서 그래프와 [선택 명세](selection.schema.json)를 만든다. 다른 근거와 초안이 들어갈 수 있다. 여러 시점에 읽은 자료이며 원자적 스냅숏을 보장하지 않는다.
2. `localFiles()`가 `graph.jsonld`와 `selection.json`을 담은 메모리 객체를 돌려준다. 신뢰하는 호스트가 필요할 때만 보호된 폴더에 쓴다. `receiptDigest`, 원문 경로와 PKS 원천 이름은 별도 신뢰 경로로 묶는다. 지문으로 서명이나 발신자를 인증할 수 없다.
3. Rust `pks::adapters::folio::review::ReviewFiles`에서 파일을 열고 `candidates` → `verify` → `preview` 순으로 검토한다. 원장과 관련 결정까지 볼 권한이 필요하다. 기록의 인용 일치는 지지 여부를 보증하지 않는다. 선택 결과만 잘라 내보내면 기존 다른 기록이 철회될 수 있어 문서 전체를 전달한다. 공유 승인과 실제 기록은 PKS에서 따로 처리한다.

이 연결은 소스에 추가한 선택 기능이다. 앱에 키나 계정을 추가하지 않는다. 기기 실행과 패키지 간 호환성 검증은 남아 있다.
