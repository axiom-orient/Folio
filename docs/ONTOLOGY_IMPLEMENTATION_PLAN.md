# Folio 개인용 모바일 온톨로지 구현계획

- 최초 결정일: 2026-12-03. 최종 계약·자료 확인: 2026-12-04, Asia/Seoul.
- 상태: **온톨로지·모바일·공통 제품 명령·Mac CLI·외부 MCP 구현 반영**. 이번 최종 계약과 실행 근거는 28절, 이전 근거는 25–27절이다. 실기기 품질·외부 에이전트 호스트 호환·배포 완료를 뜻하지 않는다.
- 구현 기준: Folio 5416b752ee2ea944816a3a04e3319b567772cdc5 이후의 이번 작업 트리.
- 비교 기준: Utopia 1f0de34c249f7897cde465592f6953335eda556c.
- 제품 목표: 개인이 모바일에서 자료와 자신의 생각을 개념·관계·주장으로 조직하고, 필요한 맥락과 근거를 다시 사용할 수 있는 온톨로지.
- 문서 책임: 방향·계약·구현 범위와 이번 검증을 한곳에서 관리한다. API 사용법은 [SDK 계약](SWIFTPM_SDK.md), 원문 검사는 [원문 검증](EVIDENCE_VERIFICATION.md), 공개 배포와 실기기 검증 기록은 [릴리스](RELEASE.md)가 정본이다.

## 1. 최종 결정과 이전 판단의 수정

**Folio의 원문·로컬 저장·승인·복구 기반을 유지하면서, 개인 지식을 직접 표현하고 탐색하는 온톨로지로 확장한다.** Utopia 서버를 합치거나 기업용 그래프를 축소 복제하는 방식은 채택하지 않는다.

이전의 “직접 통합할 코드가 없다”는 판단은 서버·DB·자동 쓰기 이식에 대해서는 유지한다. 그러나 “O1–O3를 유지하고 관계 기능은 수요가 생기면 생각한다”는 제품 권고는 이번에 명시된 목표에 충분하지 않다. 개인용 온톨로지가 목표라면 관계의 의미, 분류, 개인 작성, 구조 질의는 핵심 기능이다. 현재 구현을 보존할 이유와 목표 기능을 유보할 이유는 같지 않다.

| 이전 판단 | 최종 판단 | 이유 |
| --- | --- | --- |
| Postgres·Rust 서버·기업 콘솔 통합 불필요 | 유지 | 개인 모바일의 핵심 작업에 운영 서비스와 두 번째 정본을 추가한다. |
| 검색·인용·별칭·주장만으로 현 범위를 유지 | 수정 | 자료 검색은 기반이며, 개인의 개념·대상·관계·설명을 직접 다룰 수 있어야 한다. |
| 모든 채택 개념에 외부 자료 인용 요구 | 수정 | 개인의 가설·분류·새 아이디어는 외부 인용 없이도 존재할 수 있다. |
| 원문 인용의 엄격한 검증 유지 | 유지 | 개인 작성 허용이 외부 인용 검증을 완화하는 근거는 아니다. |
| 시간 이력을 가장 유력한 차용 후보로 제시 | 우선순위 하향 | 개인의 이해·맥락·재사용이 먼저다. 날짜는 필요할 수 있지만 기업 사실의 교체 시간선이 기본 축은 아니다. |
| O4 관계 탐색은 조건부 후속 | 필수 Target으로 변경 | 사용자가 제품 방향을 개인용 온톨로지로 명시했다. |
| O5 생성형 설명은 조건부 후속 | 유지 | 온톨로지 기능은 LLM이 없어도 성립해야 한다. |

이 계획은 개인용이라는 이유로 “시간이 필요 없다”, “동기화 충돌이 없다”, “모든 데이터가 참이다”라고 가정하지 않는다. 한 사람이 여러 기기에서 편집하며, 생각과 자료는 바뀔 수 있다. 다만 기업 조직의 상태 교체를 모든 지식의 기본 의미로 강제하지 않는다.

## 2. 개인용 모바일이라는 전제

### 2.1 사용자 작업

기존 PDF·Markdown 제품 범위에 맞춰 다음을 대표 과업으로 삼는다. 이는 구현·평가용 가정이며 실제 사용자 관찰 결과는 아니다.

1. 책이나 논문을 읽다 새로운 개념을 기존 개념과 연결한다.
2. 자기 생각을 먼저 적고, 나중에 관련 자료와 근거를 연결한다.
3. 같은 용어를 다른 분야에서 다른 뜻으로 사용한다.
4. 두 자료의 주장을 조건·단위·판본과 함께 비교한다.
5. 개인 프로젝트에서 이전에 정리한 개념·방법·주장을 다시 꺼내 쓴다.
6. 중간에 앱을 닫아도 같은 개념·원문 위치·작성 중인 관계로 돌아온다.

시험 준비·연구·글쓰기·개인 프로젝트는 이 구조를 사용하는 예다. 일정·습관·건강·가계·연락처를 모두 수집하는 생활 플랫폼으로 범위를 확대하지 않는다.

### 2.2 기업 업무와 달라지는 설계

| 축 | 기업 지식 서비스에서 흔한 전제 | Folio의 선택 |
| --- | --- | --- |
| 중심 대상 | 회사가 관리하는 사실·운영 상태 | 개인이 이해하고 사용하는 개념·자료·생각 |
| 유효성 | 선언한 단일값 상태의 교체 | 조건과 관점이 다른 주장들의 공존 |
| 어휘 | 공유 스키마·업무 정의 | 작은 기본 어휘와 개인이 추가하는 관계 |
| 판단 권한 | 자동 처리와 담당자 검토 | 사용자의 명시 작성·채택 |
| 유지 작업 | 수집·거버넌스·대량 검토 | 읽는 자리에서 작은 연결을 끝냄 |
| 성능 | 서버 처리량·일괄 작업 | 짧은 응답·제한된 메모리·중단과 재개 |
| 연결 | 상시 모델·DB·연결기 | 기본 로컬 동작, 선택한 iCloud·provider |
| 시각화 | 전체 조직 그래프·운영 대시보드 | 선택 개념 주변과 관계 문장 |
| 데이터 불완전성 | 수집 범위·업무 규칙으로 보완 | “아직 모름”, “내 생각”, “출처 확인 필요”를 보존 |

“모바일”은 단순히 작은 화면을 뜻하지 않는다. 중단·오프라인·키보드·한 손 입력·기기 자원·개인 정보 노출을 설계 계약에 포함한다.

### 2.3 온톨로지 완료의 최소 조건

Folio가 온톨로지 기능을 제공한다고 말하려면 다음 여섯 가지를 충족해야 한다.

- 이름과 ID가 분리된 개념·분류·개별 대상을 저장한다.
- 관계에 이름뿐 아니라 방향·설명·허용 대상·계산 의미가 있다.
- 관계를 주장 단위로 저장하여 조건·출처·작성·채택 상태를 보존한다.
- 선언한 구조를 검증하고, 제한된 규칙의 결과를 근거 경로와 함께 읽는다.
- 자료 제목이나 문구에 없는 관계 질문에도 저장 구조로 답한다.
- 모델·서버 없이도 만들기·연결하기·찾기·원문 확인이 가능하다.

태그 수, 노드 수, 캔버스 존재, 자연어 채팅만으로 완료를 판정하지 않는다.

## 3. 연구·표준에서 확인한 것과 이 계획의 선택

아래 자료는 원 논문·저자/연구기관 공개본·공식 표준·공식 개발 문서다. 문헌의 주장을 Folio의 성능·선호도·학습 효과 검증으로 확대하지 않는다.

| 근거 | 확인한 내용 | Folio에 적용할 선택 | 적용 한계 |
| --- | --- | --- | --- |
| [Noy·McGuinness, Ontology Development 101][R1] | 온톨로지는 용어·속성·관계·제약을 명시하며, 답해야 할 질문으로 범위를 정할 수 있다. | 실제 질문으로 모델과 인수 기준을 연결한다. | 특정 모바일 UI나 엔진을 지정하지 않는다. |
| [Balog·Kenter, Personal Knowledge Graphs, 2019][R2] | 개인적으로 중요한 대상·관계, 희소한 지식, 개인이 필요한 속성의 선택을 다룬다. | 외부 KG에 없는 개인 대상과 불완전한 기록을 허용한다. | 논문은 연구 의제다. 사용자 중심의 모든 노드 연결·개인 비서 구조를 Folio에 강제하지 않는다. |
| [Novak·Cañas, Concept Maps, 2008][R3] | 개념 사이의 연결어가 의미 있는 명제를 만든다. | 선을 잇는 대신 관계를 문장으로 읽고 작성한다. | 개념지도와 형식 온톨로지는 동일하지 않다. |
| [Nesbit·Adesope, 메타분석, 2006][R4] | 개념지도 학습 연구에서 기억 성과와의 연관이 있었으며 조건별 이질성도 크다. | 관계를 직접 설명하고 비교하는 과업을 평가한다. | 모바일 무한 캔버스나 Folio의 학습 효과가 입증됐다는 뜻은 아니다. |
| [Kleppmann 외, Local-first software, 2019][R5] | 로컬 작업·오프라인·장기 보존·사용자 통제를 함께 다룬다. | 파일 정본과 선택형 동기화를 유지한다. | 논문에 CRDT가 등장한다는 이유로 현재 CAS writer를 교체하지 않는다. |
| [W3C SKOS][R6] | 개념의 이름·별칭·상하위·연관을 구분한다. 직접 상하위와 전이적 도달 관계도 다르다. | 개념 분류와 연관의 계산 의미를 구분한다. | SKOS 개념 계층을 클래스의 부분집합 관계로 자동 해석하지 않는다. |
| [W3C OWL 2 Primer][R7] | 클래스·개체·속성과 논리적 함의를 정의하며, 미기재를 거짓으로 보지 않는다. | 클래스·개체를 구분하고 모름을 보존한다. | 전체 OWL 2 구현이나 reasoner 준수를 선언하지 않는다. |
| [W3C SHACL][R8] | 그래프가 지정한 조건에 맞는지 검증한다. | 로컬 구조 검증과 사실의 진실 판단을 분리한다. | 제한된 내부 검증기를 SHACL 준수 엔진이라고 부르지 않는다. |
| [W3C N-ary Relations][R9] | 관계 자체를 자원으로 두어 추가 정보를 표현할 수 있다. | 기존 Assertion을 관계 기록의 단위로 재사용한다. | 인용·조건을 버린 전역 삼중항으로 축소하지 않는다. |
| [W3C PROV-O][R10] | 생성·사용·파생·행위자의 출처 모델을 제공한다. | 사용자 작성·모델 제안·채택·자료 출처를 구분한다. | provenance가 진실이나 암호학적 작성자 인증을 뜻하지 않는다. |
| [W3C Web Annotation][R11] | 인용·위치 selector와 대상 표현의 상태를 구분한다. | 기존 revision·UTF-8·PDF producer 검증을 유지한다. | 표준의 문자 위치를 Folio의 byte offset과 그대로 대응시키지 않는다. |
| [Apple Tab bars][R12]·[Accessibility][R13] | 목적지와 동작을 구분하고 상태를 보존하며 대체 접근을 제공한다. | 작은 목적지 수·문장형 관계·목록 대체·복귀 상태를 설계한다. | 아래 화면 수와 예산은 Folio의 설계 선택이다. |
| [Apple Background Tasks][R14] | 백그라운드 실행은 제한·취소·자원 관리의 영향을 받는다. | 작은 작업·checkpoint·재개를 우선한다. | 서버 worker처럼 상시 실행을 가정하지 않는다. |
| [SQLite WITH][R15] | 제한을 둔 계층·그래프 질의가 가능하다. | 기존 SQLite 안에서 bounded 질의를 구현한다. | 공식 기능 존재는 목표 기기의 지연 실측을 대신하지 않는다. |
| [RDF 1.1][R16]·[JSON-LD 1.1][R17] | 식별자·삼중항·데이터셋·직렬화의 계약을 제공한다. | 명시된 부분집합으로 읽기 전용 내보내기를 제공한다. | 임의 RDF/OWL import나 SPARQL 서버까지 약속하지 않는다. |

위에서 도출한 제품 선택은 **개인이 작성하는 작고 명시적인 의미 모델 + 조건·근거를 가진 주장 + 계산 가능한 제한된 구조**다. 이는 문헌에서 단일 정답으로 증명한 구성이 아니라 현재 목표·코드·모바일 비용을 함께 고려한 권고다.

## 4. 대안 비교와 결정이 뒤집힐 조건

| 대안 | 얻는 것 | 비용·실패 가능성 | 결정 |
| --- | --- | --- | --- |
| 현재 O1–O3만 유지 | 안정된 원문·검색·승인 | 개인 작성·관계 의미·구조 질의가 부족 | 최종 제품 목표로는 부족 |
| Utopia 전체 또는 유사 서버 도입 | 기업 수집·시간 그래프·운영 기능 | 서버·모델·DB·동기화 정본·운영 부담 | 제외 |
| 범용 RDF/OWL 편집기와 전체 reasoner | 넓은 표준 표현력 | 복잡한 작성·설명·실행·호환성 범위 | 초기 범위에서 제외 |
| 태그·백링크·그래프 화면만 추가 | 빠른 구현·시각적 탐색 | 관계의 의미·조건·분류 질의가 해결되지 않음 | 보조 표현으로만 사용 |
| 현재 도메인 모델을 개인용 온톨로지로 확장 | 기존 자료·안전한 저장 재사용, 로컬 구조 질의 | 버전 전환·의미 검증·모바일 UX 구현 필요 | **채택** |

선택을 뒤집는 조건은 다음과 같다.

- 핵심 사용자 작업이 외부 OWL 온톨로지의 손실 없는 왕복과 복잡한 논리 검증으로 바뀌면 표준 엔진 도입을 재검토한다.
- 기업 조직의 다중 사용자·대량 연결기·상시 운영이 제품의 주목적이 되면 별도 서버 제품을 검토한다.
- 아래 대표 과업에서 관계 작성의 부담이 재사용 이득을 계속 초과하면 입력 방식을 단순화한다. 그 경우에도 관계 의미를 없애고 캔버스만 남기는 해결은 선택하지 않는다.

## 5. 현재 구현과 범위

아래는 이번 구현을 반영한 상태다. 실행 증거와 미확인 환경은 25–28절에서 구분한다.

| 영역 | 현재 구현 | 경계 | 근거 |
| --- | --- | --- | --- |
| 자료 정본 | Markdown·PDF, scope·revision 검사 | 유지 | [자료 수집][C1] |
| Concept | v1 보존, v2 개인 정의·개념/분류/개별 대상·언어별 이름·별칭 | ID로 구별하며 동명 자동 병합 없음 | [Concept][C2] |
| Concept 채택 | userAuthored/modelProposal/automation 출처가 있는 v2는 인용 없이 저장 | quoted 검사를 생략하는 옵션은 없음 | [Concept 검증][C2] |
| Assertion | 기존 원문 항목 + v2 text/binary·출처·revises·retired codec | binary는 기존 Assertion이 소유하며 별도 edge 파일 없음 | [Assertion][C3] |
| 주장 비교 | 표현 차이·미기재 | 관계를 따라 모으되 자동 진실 판정은 유보 | [비교][C4] |
| 기존 온톨로지 | types/relations와 독립된 knowledge profile | 지원하지 않는 knowledge 의미는 진단·쓰기/계산 차단 | [스키마][C5] |
| 기존 관계 | 문서 frontmatter·링크·유사도 제안 | 개념·주장을 연결하는 관계와 구분 | [문서 관계][C6] |
| 원문 검색 | lexical·dense·Concept RRF, relevance 검사 | 기존 source-only 계약 유지 | [통합 조회][C7] |
| 개념 검색 | 개인 노드를 포함하는 별도 지식 목록·이름/별칭 검색·cursor | 기존 source-only 검색에는 개인 문장을 근거로 넣지 않음 | [개념 조회][C8] |
| 파생 DB | ontology component v2의 노드·관계·의존 revision 색인 | 부분 inventory로 전체 cache를 교체하지 않음 | [projection][C9] |
| writer | 같은 prepare/execute/status와 schema·endpoint 의미 binding | CAS·intent·receipt-first 유지, 미확정 자동 재실행 없음 | [기록 writer][C10] |
| SDK | 지식 목록·정확 ID·이웃·분류·경로·구조 검증·profile·JSON-LD façade | SDKUI는 Core만 의존하는 선택형 읽기 화면 | [FolioSession][C11] |
| 모바일 화면 | 지식/자료 목적지·개인 작성·관계 폼·상세·계산 전제 | 자료 navigation과 strict source reader 재사용 | [iOS root][C12] |
| 기존 작성 폼 | 인용에서 용어 연결·주장 저장 경로 유지 | 개인 작성은 같은 writer를 쓰는 간결한 폼 | [개념 폼][C13] |
| 동기화·충돌 | 기존 계정/파일 경계 + 순환·끊긴 참조·개정 분기 진단 | iCloud 실제 다중 기기 검증은 별도 미확인 | [충돌 처리][C14] |
| 초안 | 기존 계정·자료함별 repository에 지식 초안·미확정 operation 보존 | 새 source writer·독립 재시도 엔진 없음 | [SDK][C11]·[앱 초안][C15] |

현재 Concept의 domain은 구분을 위한 문자열이다. 이를 formal class ID로 자동 바꾸지 않는다. 기존 conceptIDs 배열도 “이 주장과 관련한 개념”이며, 배열 순서에서 주어·목적어를 추정하지 않는다.

기존 문서 관계가 valid라는 결과는 그 문서 연결이 현재 문서 스키마에 맞는다는 뜻이다. 그 결과를 새 개념 관계의 검증이나 사실의 진실로 재사용하지 않는다.

## 6. 반드시 답해야 할 개인 질문

아래 자료명·대상은 합성 fixture다. 실제 논문이나 실제 사용자의 생각을 대신하지 않는다. 자연어 이해는 필수 조건이 아니며, 목록·필터·관계 선택으로 같은 질의를 실행할 수 있어야 한다.

| ID | 과업·질문 | 필요한 모델 | 관측 가능한 인수 결과 |
| --- | --- | --- | --- |
| CQ01 | 자료 없이 “회상 연습”이라는 내 개념을 만든다. | 개인 Concept | 생성·종료·재실행 후 같은 ID로 열리고 “직접 작성·외부 인용 없음”이 보인다. |
| CQ02 | “회상 연습”과 내가 등록한 영어 별칭으로 같은 개념을 찾는다. | 언어별 labels | 한 ID가 검색되며 원문 인용과 혼동하지 않는다. |
| CQ03 | 통계의 “모형”과 디자인의 “모형”을 구별한다. | ID·domain | 이름이 같아도 합치지 않고 선택 근거를 보여준다. |
| CQ04 | “회상 연습은 학습 전략의 하위 개념”을 기록한다. | broader Assertion | 방향·관계 뜻·작성 상태를 문장으로 읽는다. |
| CQ05 | “내 실험 A는 학습 실험의 사례”를 기록한다. | individual·class·instanceOf | 개념 상하위와 사례 분류를 구별한다. |
| CQ06 | 학습 실험이 학습 활동의 하위 분류일 때 내 실험의 분류를 찾는다. | subclassOf·제한 추론 | 선언한 두 전제와 함께 상위 분류를 설명한다. |
| CQ07 | 같은 개념에 대한 자료 A·B의 주장을 읽는다. | 기존 Assertion·conditions | 조건·단위·판본을 보존하고 값 차이를 자동 상충으로 단정하지 않는다. |
| CQ08 | 내 주장 A가 주장 B를 지지한다고 연결한다. | Assertion→Assertion | “내가 지지 관계로 연결함”을 표시하고 논리적 함의로 확대하지 않는다. |
| CQ09 | 내 프로젝트에서 쓴 방법과 관련 자료를 다시 찾는다. | 개인 대상·custom predicate·evidence | 관계를 따라 선택 범위 안의 기록과 근거를 연다. |
| CQ10 | 읽던 PDF에서 개념을 연결하고 돌아간다. | source anchor·navigation | 같은 페이지·영역·스크롤로 복귀한다. |
| CQ11 | 연결한 원문이 바뀌거나 내려받아지지 않았다. | currentness | 개념은 유지하고 해당 출처만 재확인 대상으로 표시한다. |
| CQ12 | 저장 직후 응답을 잃고 앱을 다시 연다. | operation·receipt | 같은 operationID 결과를 확인하며 중복 관계를 만들지 않는다. |
| CQ13 | 두 기기에서 만든 연결이 동기화 후 순환한다. | 검증·부분 상태 | 자료를 지우지 않고 순환을 표시하며 해당 추론을 중단한다. |
| CQ14 | 특정 자료만 선택한 상태에서 관계를 탐색한다. | 명시 scope | 선택 밖 자료를 암묵적으로 읽거나 인용하지 않는다. |
| CQ15 | 내 지식을 내보낸다. | portable IDs·reified claims | 개인 작성·조건·근거·검증 한계를 보존하고 무조건적 사실로 평탄화하지 않는다. |

CQ01–CQ14는 핵심 온톨로지 출시 범위다. CQ15는 같은 릴리스의 데이터 이동성 완료 기준으로 포함한다. LLM 답변 생성과 전체 그래프 캔버스는 이 기준의 선행조건이 아니다.

## 7. 모바일 정보 구조와 완료 흐름

### 7.1 목적지

iPhone의 최상위 목적지는 **지식 / 자료** 두 개로 한다. 검색은 각 목적지에서 접근하는 공통 조회 기능으로 재사용하고, 추가·연결·검토는 현재 대상의 동작으로 둔다. 설정·자료함 선택을 새 작업 탭으로 늘리지 않는다. 이는 목적지와 동작을 구분하는 Apple 지침을 적용한 제품 선택이다.[R12]

- 지식 화면: 개념·연결 목록과 “개념 추가”를 주 동작으로 제공한다. 빈 상태의 추가 버튼과 toolbar 버튼을 중복 표시하지 않는다. 자료 연결·필터·내보내기는 보조 메뉴에 둔다.
- 기존 설치: 현재 문서 복구와 마지막 목적지를 우선하여 새 UI 때문에 읽던 자료를 잃지 않는다.
- 지식 목록: 개념/분류/대상과 주장 필터, 이름 검색, 분야 구분, 직접 작성/자료 연결 구분을 제공한다.
- 자료 화면: 현재 자료함·원문 읽기·편집·가져오기 흐름을 유지한다.
- iPad·Mac: 같은 목적지·선택·도메인 API를 split view/기존 sidebar에 적응한다. 더 넓다는 이유로 새 schema 관리자 화면을 항상 노출하지 않는다.

현재 iOS path는 문서 ID 문자열을 사용한다. 새 개념 ID를 그 문자열 경로에 섞어 문서처럼 열지 않는다. 지식 목적지의 typed route와 기존 자료 경로를 root의 단일 navigation owner 아래에서 관리한다. 각 화면이 두 번째 전역 selectedConcept 저장소를 만들지 않는다.

### 7.2 개념 상세

상단에는 이름·분야·짧은 정의와 작성 출처를 둔다. 다음 순서는 “연결”, “주장”, “자료”다.

관계 행은 “회상 연습 → 상위 개념 → 학습 전략”처럼 읽히며, 관계 설명·조건·직접 기록/계산 결과를 펼칠 수 있다. 원문 근거가 있으면 현재 source reader로 연다. 외부 인용이 없는 개인 정의도 동일한 개념 상세에서 읽는다.

이름은 navigation 제목과 본문에서 반복하지 않는다. 빈 자료 영역과 정상적인 새 개념의 스키마 준비 안내는 표시하지 않는다. 관계 뜻·계산 전제·상세 진단은 필요할 때 펼치며, 출처 구분과 실제 오류·복구 행동은 유지한다. 작성 폼은 이름과 선택 정의를 바로 보여주고 다른 이름·분야·종류만 접는다.

source가 stale이어도 개념과 사용자의 문장을 목록에서 숨기지 않는다. 원문 일치나 source-backed 추론에 참여할 권한만 별도로 제한한다.

### 7.3 관계 작성

1. 현재 개념 또는 주장에서 “연결”을 누른다.
2. 관계를 고른다. 이름·문장 예시·방향을 함께 보여준다.
3. 대상 ID를 선택한다. 동명 후보는 분야와 짧은 설명으로 구분한다.
4. 조건·자료 근거는 필요할 때 추가한다.
5. 완성된 관계 문장과 출처를 확인하는 같은 폼에서 “저장”한다.

형식 검사는 내부 prepare에서 수행하고 마지막 저장 동작을 정확한 payload에 대한 사용자 채택으로 취급한다. 같은 내용을 다시 확인하는 별도 승인 팝업을 기본으로 추가하지 않는다. 새 대상이 필요하면 우선 그 대상을 기존 writer로 저장한 뒤 관계를 준비한다. 여러 파일을 한 번에 쓴 것처럼 표시하지 않는다.

현재 상세의 노드는 주어로 채우고, 대상 이름은 기존 label/alias 검색으로 좁힌다. 최근 사용한 관계와 짧은 예문을 먼저 제시하되 의미가 다른 관계를 모델이나 유사도로 자동 확정하지 않는다. 기존 두 개념의 연결은 관계 선택·대상 선택·저장을 같은 작성 화면에서 끝내며, 조건·인용·정의 편집은 필요할 때만 펼친다. 이미 저장된 정보를 다시 입력시키지 않는다.

관계 종류를 새로 만들 때 필요한 기본 입력은 이름·설명·방향이다. 허용 대상 종류는 기본 범위를 제시하고 상세 설정으로 둔다. 사용자가 class 계층을 먼저 설계해야 개념 하나를 만들 수 있는 흐름은 피한다.

### 7.4 작성과 중단

- 관계 폼의 subject·predicate·target·조건·검토한 근거·base revision을 초안으로 보존한다.
- 초안 저장은 source에 채택한 관계를 쓰지 않는다.
- Back·sheet 닫기·앱 전환·프로세스 종료는 사용자 채택을 대신하지 않는다.
- 복귀 때 원문·대상·스키마가 바뀌었으면 초안을 보존하고 바뀐 항목만 다시 선택하게 한다.
- source commit 결과를 모르면 기존 operation 관측을 먼저 수행한다.
- 한국어 IME 조합 중 외부 상태 갱신이 TextField/편집기를 재생성하지 않도록 한다.

### 7.5 접근성

관계의 방향·뜻·상태는 색과 선만으로 전달하지 않는다. VoiceOver는 “회상 연습, 상위 개념, 학습 전략, 직접 기록, 외부 인용 없음”처럼 읽어야 한다. 드래그 연결·핀치·그래프 점 선택 없이 목록과 버튼으로 모든 핵심 과업을 끝낼 수 있어야 한다.[R13]

Dynamic Type의 접근성 크기, 한국어 긴 이름, 키보드 표시, Reduce Motion, iPad 좁은 창을 인수 조건에 포함한다. 주요 작성 동작의 터치 영역은 제품 목표로 44×44 pt 이상을 잡되 이것을 모든 시스템 컨트롤의 현행 절대 최소 규정이라고 설명하지 않는다.

## 8. 의미 모델: 세 층과 하나의 기록 경로

~~~mermaid
flowchart TD
  A["원문 PDF·Markdown"] --> E["검증한 Evidence"]
  U["사용자 작성"] --> R["Concept·Assertion 정본 Markdown"]
  E --> R
  M["선택형 모델"] --> D["검토 전 draft"]
  D --> R
  S["_ontology.md 지식 정의"] --> V["형식·의미 검증"]
  R --> V
  V --> P["기존 SQLite의 지식 projection"]
  P --> Q["목록·이웃·경로·제한 추론"]
  E --> Q
  Q --> UI["모바일 상세·원문 복귀"]
~~~

모델에서 R로 가는 경로에는 사용자의 명시 저장이 필요하다. 다이어그램의 선은 자동 채택을 뜻하지 않는다.

| 소유 대상 | 정본·권한 소유자 | 다른 층이 할 수 있는 일 |
| --- | --- | --- |
| 원본 bytes·인용 | 기존 WikiWorkspace/source reader | 현재 bytes를 검사한 범위에서 참조 |
| 개인 개념·주장·관계 | 기존 knowledge record Markdown | 재생성 가능한 projection과 조회 |
| 관계 정의·제약 | 해당 workspace의 _ontology.md | definition fingerprint를 가진 검증·query |
| 작성 초안·미확정 operation | 기존 호스트별 복구 체계 | UI 복원·결과 관측 |
| SQLite·추론 결과 | 파생 상태 | 삭제·재구축 가능, source writer 권한 없음 |
| 모델 응답 | 읽기 전용 proposal | 승인 payload의 후보, 자체 commit 권한 없음 |

원문, 내 기록, 계산 결과를 모두 “fact”라는 동일한 상태로 합치지 않는다. 그렇다고 별도의 raw graph·typed graph 서버를 만들지도 않는다. 기존 record가 직접 기록을 소유하고, 그 record에서 관계 projection과 계산 결과를 만든다.

## 9. 노드·분류·관계의 최소 계약

### 9.1 노드 종류

Concept record의 version 2에 nodeKind를 추가한다. 저장 artifact와 ID 체계는 기존 concept record를 재사용한다.

| nodeKind | 예 | 의미 |
| --- | --- | --- |
| concept | 회상 연습, 인지 부하, 내 글의 주제 | 뜻을 조직하는 개념 |
| class | 학습 실험, 학습 활동 | 사례를 분류하는 범주 |
| individual | 내 실험 A, 개인 프로젝트 B | 구별되는 하나의 대상 |

같은 이름의 concept와 class는 자동으로 같은 노드가 되지 않는다. class를 개념 노드와 동시에 사용하는 OWL punning은 초기 범위에 넣지 않는다. 기본 생성은 concept이며 “분류로 만들기”, “개별 대상으로 만들기”를 명시 선택할 수 있다.

기존 version 1 Concept는 의미를 추가 추정하지 않고 concept로 읽는다. domain은 계속 표시용 구분이다. 분류는 별도의 instanceOf/subclassOf 주장으로 표현한다.

### 9.2 안정 ID

- 노드·주장의 현재 recordID는 유지한다. 경로·제목·별칭은 ID가 아니다.
- workspace를 복사한 행위를 같은 자료함으로 볼지 별도 자료함으로 볼지는 기존 identity 계약을 따른다.
- 서로 다른 workspace의 같은 recordID를 결합하지 않는다.
- 내보내기 식별자는 workspace ID와 recordID를 포함하는 IRI로 결정적으로 만든다.
- 이름 정규화는 검색용이다. 인용 문자열·사용자 본문·numeric literal을 정규화한 값으로 덮어쓰지 않는다.
- 이름 유사도·동일 label·외부 URI 일치만으로 노드를 자동 병합하지 않는다.
- 외부 사전 연결은 externalReference일 뿐, owl:sameAs로 자동 내보내지 않는다.

### 9.3 관계는 기존 Assertion 안에 저장

새로운 별도 relation 정본이나 relation writer를 만들지 않는다. Assertion version 2의 form을 다음 두 종류로 확장한다.

- text: 기존 자유 문구 주장. conceptIDs는 관련 개념의 목록이다.
- binary: subject, predicateID, object를 가진 관계 주장. 문구·조건·값·단위·판본·evidence도 같은 record에 남는다.

NodeRef는 concept record 또는 assertion record의 ID를 가리킨다. source는 기존 evidence 연결로 표현하고 초기 binary endpoint로 새 source ID 모델을 추가하지 않는다. 자료 노드는 화면에서 evidence를 통해 보여줄 수 있지만 그 projection은 새로운 정본이 아니다.

object는 노드 참조 또는 기존 value 필드를 가리키는 valueField다. 숫자·단위·날짜의 원문을 별도 object 값에 복제하지 않는다. typed number/date/bool 변환은 파생 검사 결과이며 원래 문구를 보존한다. 수치의 자동 단위 환산은 초기 범위에 없다.

정확한 인용이 있다고 해서 binary form의 해석까지 원문이 논리적으로 입증한 것은 아니다. 원문 문구의 일치와 “이 관계로 연결하겠다”는 사용자 판단을 따로 표시한다. 인용을 사용한 관계도 사용자나 모델이 제안하고 사용자가 채택한 구조화라는 출처를 유지한다.

### 9.4 기본 관계와 계산 의미

| predicate | 대상 | 직접 기록의 의미 | 허용 계산 |
| --- | --- | --- | --- |
| broader | concept → concept | 오른쪽이 상위 개념 | 별도의 broaderReachable 경로 |
| related | concept ↔ concept | 연관된 개념 | 반대 방향 조회, 전이 없음 |
| subclassOf | class → class | 왼쪽 분류가 오른쪽의 하위 분류 | 상위 분류 도달 |
| instanceOf | individual → class | 왼쪽 대상이 해당 분류의 사례 | subclassOf를 통한 상위 분류 |
| supports | assertion → assertion | 사용자가 지지 관계로 연결 | 직접 관계 조회 |
| challenges | assertion → assertion | 사용자가 문제 제기 관계로 연결 | 직접 관계 조회 |
| custom | 허용한 nodeKind 또는 valueField | 사용자가 정의한 관계 | 직접·역방향 조회만 |

SKOS의 broader는 직접 계층과 전이적 도달을 구분한다. “A broader B, B broader C”에서 직접 기록 A broader C가 있는 것처럼 표시하지 않는다. 또한 broader를 subclassOf로 바꾸거나 related를 전이시키지 않는다.[R6]

supports와 challenges는 사용자의 해석이다. 자동 논리 함의·객관적 반박 인증·수치 충돌 판정으로 사용하지 않는다. “선행 학습”, “원인”, “비슷함”, “응용” 같은 custom 관계에도 전이·대칭을 자동 부여하지 않는다.

기본 predicate는 예약 ID와 profile version을 갖는다. 초기 프로필의 의미를 파일에서 임의 변경하면 지원하지 않는 정의로 표시하고 해당 계산을 중단한다. custom 정의의 이름·별칭 변경은 같은 ID를 유지할 수 있으나 의미를 바꾸면 새 ID로 만든다.

## 10. 외부 근거와 개인 작성의 구분

### 10.1 세 상태를 독립적으로 유지

| 축 | 가능한 상태 | 뜻 |
| --- | --- | --- |
| 채택 | draft / accepted / retired | 사용자가 현재 사용하는 기록인지 |
| 작성 출처 | sourceSelection / userAuthored / modelProposal / automation / unspecified | 어디에서 문구·관계가 왔는지 |
| 근거 현재성 | current / changed / inaccessible / unknown / notApplicable | 연결한 원문을 지금 검증할 수 있는지 |

accepted는 진실 인증이 아니다. notApplicable은 current와 같지 않다. 근거가 없는 개인 개념·생각에는 외부 원문 검사를 적용할 대상이 없다는 뜻이다.

기존 v1 record는 임의로 userAuthored 또는 모델 생성으로 분류하지 않는다. 원문 근거는 기존 규칙으로 확인하고, 당시 작성 경로를 알 수 없으면 unspecified로 남긴다.

### 10.2 Concept version 2

- labels·domain·mentions·state를 유지한다.
- nodeKind, 선택형 definition, provenance를 추가한다.
- 명시적인 개인 개념은 accepted 상태에서 mentions가 비어 있을 수 있다.
- sourceSelection에서 시작한 정의를 quoted로 표시하려면 실제 검증된 인용이 있어야 한다.
- 외부 인용이 없는 정의는 “직접 작성” 또는 “모델 제안·사용자 채택”으로 표시한다.
- 정의가 없는 이름만의 개념도 허용한다. 모름을 채우기 위해 모델 호출을 강제하지 않는다.
- 개인 개념을 검색·조회하려고 primary-source mention을 허위로 만들지 않는다.

### 10.3 Assertion version 2

문구의 origin은 quoted, interpretation, unquoted를 구분한다.

- quoted: 기존 exact 인용 규칙을 유지한다.
- interpretation: 연결한 근거를 사용한 해석이며 원문과 같은 문구라고 주장하지 않는다.
- unquoted: 외부 인용 없이 작성한 문구다. provenance로 사용자 작성과 모델 제안을 구분한다.

unquoted는 외부 evidence가 없는 경우를 허용하지만 “원문에서 확인됨”으로 표시하지 않는다. 개인이 직접 적은 값·단위도 자신의 문구로 남기며 외부 자료의 quoted 값으로 승격하지 않는다.

source-backed 저장에서는 현재의 support evidence·같은 실제 원본·숫자 경계·producer·좌표 검사를 유지한다. 기존 v1 검증에 예외를 끼워 넣어 새 입력을 통과시키지 않는다. v1은 종전 계약, v2는 명시한 새 계약으로 같은 codec에서 구분한다.

### 10.4 모델 출처의 세탁 방지

provider는 provenance를 userAuthored로 정할 수 없다. 호스트가 실행 경로에서 modelProposal과 provider/model/input identity를 결속한다. 사용자가 문구를 고치거나 채택해도 최초 모델 출처를 지우지 않고 사용자 편집·채택을 추가로 기록한다.

source에 대한 직접 파일 편집은 사용자 통제 범위다. provenance는 기록된 경로의 설명이며 서명 기반 작성자 증명이 아니다. 앱을 거친 모델 호출의 권한 경계와 임의 파일의 작성자 인증을 혼동하지 않는다.

### 10.5 생각의 변경

일반 파일 수정은 현재 CAS·revision 계약을 따른다. receipt가 과거 본문 전체를 보관한다고 가정하지 않는다.

이전 생각을 보존하며 고치려면 새 Assertion의 선택형 revises가 이전 Assertion ID와 검토한 revision을 참조하도록 한다. 새 record 한 개만 저장하고 이전 파일을 자동 수정하지 않는다. 두 기기가 같은 주장을 각각 개정하면 두 분기를 보이며 timestamp로 승자를 고르지 않는다. 해당 계보는 “변경안이 둘 이상”으로 표시하고 자동으로 하나의 최신 진실을 만들지 않는다.

revises는 조회·이력 연결이며 이전 주장을 자동 철회하지 않는다. 활성 여부는 각 기록의 state로 결정한다. 이전 주장을 추론 전제에서 빼려면 사용자가 그 기록을 별도로 retired로 저장한다. 두 저장 사이에는 둘 다 활성일 수 있음을 숨기지 않는다. 기업식 valid time·system time·자동 이전 값 종료는 초기 범위에 없다. 날짜가 필요한 주장은 기존 조건·판본·명시 문구를 보존한다.

## 11. 저장 포맷과 스키마

아래는 구현한 v2 codec의 입력 의미 예시다. writer는 저장 시 schema·endpoint binding과 검토 정보를 더한다. v1 전용 앱의 읽기 계약으로 표시하지 않는다.

### 11.1 개인 개념 예시

~~~json
{
  "schemaVersion": 2,
  "role": "concept",
  "recordID": "concept-retrieval-practice",
  "nodeKind": "concept",
  "domain": "내 학습",
  "labels": [
    {
      "language": "ko",
      "preferred": "회상 연습",
      "aliases": ["인출 연습"]
    },
    {
      "language": "en",
      "preferred": "retrieval practice",
      "aliases": []
    }
  ],
  "definition": {
    "text": "내가 답을 보지 않고 기억에서 꺼내 보는 연습",
    "origin": "unquoted",
    "citations": []
  },
  "mentions": [],
  "state": "accepted",
  "provenance": {
    "origin": "userAuthored"
  }
}
~~~

실제 저장은 기존 folio_ontology_record JSON scalar와 Markdown 본문 생성기를 사용한다. 이 JSON과 표시 본문이 다른 뜻을 갖지 않도록 writer의 body consistency 검사를 확장한다.

### 11.2 관계 주장 예시

~~~json
{
  "schemaVersion": 2,
  "role": "assertion",
  "recordID": "assertion-retrieval-broader",
  "statement": {
    "text": "회상 연습의 상위 개념을 학습 전략으로 정리한다.",
    "origin": "unquoted",
    "citations": []
  },
  "polarity": "affirmed",
  "conceptIDs": [
    "concept-retrieval-practice",
    "concept-learning-strategy"
  ],
  "conditions": [],
  "form": {
    "kind": "binary",
    "subject": {
      "kind": "concept",
      "recordID": "concept-retrieval-practice"
    },
    "predicateID": "urn:folio:predicate:broader",
    "object": {
      "kind": "node",
      "node": {
        "kind": "concept",
        "recordID": "concept-learning-strategy"
      }
    }
  },
  "value": null,
  "unit": null,
  "edition": null,
  "evidence": [],
  "state": "accepted",
  "provenance": {
    "origin": "userAuthored"
  }
}
~~~

실제 저장 준비에서 writer가 endpoint binding과 predicate semantic digest를 검사하고 결속한다. 예시는 입력 의미를 보여주며, 최종 승인 계획에는 검사한 binding도 포함한다. provider나 UI가 임의로 만든 “검증 완료” 값을 신뢰하지 않는다. conceptIDs는 binary endpoint의 concept 참조를 포함하도록 검증하되, 그 배열 자체에서 endpoint를 역추론하지 않는다.

### 11.3 _ontology.md의 확장

문서 관계에 쓰는 기존 types·relations를 즉시 지식 관계로 재해석하지 않는다. 같은 파일의 knowledge 하위에 이름 공간을 둔다. 아래는 frontmatter 부분의 축약 예시다.

~~~yaml
kind: ontology
types: {}
relations: {}
knowledge:
  schemaVersion: 1
  profileID: folio.personal.v1
  predicates:
    - id: "urn:folio:predicate:broader"
      label: "상위 개념"
      aliases: []
      definition: "주어보다 넓은 개념을 목적어로 연결한다."
      subjectKinds: [concept]
      objectKinds: [concept]
      rule: broaderReachable
    - id: "urn:folio:predicate:uses-in"
      label: "활용한다"
      aliases: []
      definition: "주어의 방법 또는 개념을 목적어의 개인 작업에 활용한다."
      subjectKinds: [concept]
      objectKinds: [individual]
      rule: directOnly
~~~

- 클래스 노드의 정의·이름은 concept record가 소유한다. _ontology.md에 같은 클래스 설명을 중복 저장하지 않는다.
- predicate ID·정의·허용 대상·rule은 _ontology.md가 소유한다.
- 기본 프로필 코드는 생성 템플릿과 지원 의미 검증에 사용한다. 현재 workspace의 선택한 정의를 대신하는 두 번째 변경 가능한 스키마 저장소를 만들지 않는다.
- 기존 자료함에 _ontology.md가 없을 수 있다. 읽기·검색·일반 개인 개념 생성에 이 파일 생성을 강제하지 않는다. 첫 관계 작성 시 필요한 기본 프로필을 같은 폼에서 준비하고, schema commit 완료 후 관계를 준비한다.
- schema와 관계는 별도 파일이다. 하나의 원자적 다중 파일 저장으로 표시하지 않는다. schema만 저장되고 관계 작성이 취소돼도 유효한 정의만 남는다.
- 모르는 knowledge schema/profile은 해당 관계의 새 쓰기·계산을 거부하되 원문·지원하는 기존 기록은 읽을 수 있게 한다.

저장 작업은 준비 당시의 전체 _ontology.md revision에 결속한다. 저장된 Assertion에는 predicate ID와 의미 digest도 보존한다. 의미 digest는 ID·정의·방향·허용 대상·rule·profile version을 포함하고 표시 label·alias와 구분한다. 정의가 바뀌면 과거 관계를 새 뜻으로 조용히 재해석하지 않는다. 같은 뜻의 이름 변경과 실제 의미 변경을 별도로 판정하며, 의미 변경은 새 predicate ID를 사용한다.

### 11.4 크기·본문·미래 필드

현재 record metadata 65,536 bytes, notes Markdown 256 KiB, _ontology.md 64 KiB 경계를 초기 목표에서도 유지한다. 새 필드를 넣었다는 이유로 한도를 일괄 확대하지 않는다.

알 수 없는 JSON/YAML 필드·주석·사용자 원문은 기존 손실 없는 편집 경계를 보존한다. 자신이 이해하지 못하는 새 역할·새 의미를 소거해서 구버전 모양으로 저장하지 않는다. body consistency 검사는 v1/v2의 지원 포맷별 renderer를 사용한다.

예시에 사용한 필드명의 최종 public 노출은 P1의 codec·fixture와 함께 고정한다. 이 문서에서 남긴 의미·권한·호환 조건을 바꾸는 것은 단순 rename과 다르게 취급한다.

## 12. 구조 검증과 제한된 추론

### 12.1 검증의 종류

| 검사 | 실패 시 동작 |
| --- | --- |
| record·ID·크기·형식 | 새 쓰기 거부, 기존 bytes 보존 |
| endpoint 존재·종류 | 새 저장 준비 거부 또는 동기화 후 broken reference 표시 |
| predicate 지원·의미 binding | 해당 관계를 재검토 대상으로 표시 |
| quoted evidence | 기존 엄격 검사 실패, 개인 작성으로 자동 변환하지 않음 |
| 클래스·개념 계층 순환 | 로컬 새 입력은 거부, 동기화 후 발견하면 영향 범위 계산 중단 |
| related와 계층 의미 충돌 | local profile 위반으로 설명하고 선택 수정 |
| draft·retired·미해결 분기 | 활성 추론 전제에서 제외 |
| 조건·판본이 있는 구조 관계 | 초기 closure 전제에서 제외하고 직접 기록으로 표시 |
| external sameAs·임의 rule | 자동 동일시·임의 규칙 실행 거부 |

계층 비순환과 일부 충돌 제한은 Folio 프로필의 제품 규칙이다. SKOS 일반 모델 전체가 모든 순환을 금지한다고 설명하지 않는다.

새 계층 입력의 순환 검사가 예산 안에 끝나지 않으면 비순환으로 승인하지 않는다. 초안은 보존하되 accepted 저장은 검사를 완료한 뒤 수행한다. 부분 검사·오류·규칙 위반을 같은 상태로 합치지 않는다.

OWL domain/range는 논리적 타입 추론의 의미를 가질 수 있다. Folio의 subjectKinds/objectKinds는 입력 검증 제약이며 OWL domain/range와 동일하지 않다.[R7][R8]

### 12.2 초기 규칙

1. related(A, B)를 역방향에서 조회한다. source 기록은 한 개만 유지한다.
2. broader 연쇄를 broaderReachable 경로로 보여준다. 직접 기록과 구분한다.
3. subclassOf 연쇄의 상위 클래스를 찾는다.
4. instanceOf(x, A)와 subclassOf(A, B)로 x의 상위 분류 B를 계산한다.

조건·판본·추가 문맥 제한이 있는 관계는 초기 규칙의 전제로 사용하지 않는다. 사용자 또는 모델이 새 술어를 추가했다고 이 규칙 집합을 늘리지 않는다. 일반적인 partOf·prerequisite·causes·supports 전이는 없다.

전제는 accepted·polarity=affirmed이며 참조·의미 binding이 맞아야 한다. negated·unspecified는 부정·미판정 문구로 읽고 긍정 관계의 traversal·closure에 넣지 않는다. source-backed 전제는 요구한 evidence currentness까지 통과해야 한다. 개인 작성 전제를 사용한 결과는 “내 기록에서 계산”이라고 표시한다. 검증한 인용이 있는 전제도 객관적 진실을 인증하지 않는다.

### 12.3 결과와 설명

계산 결과는 source에 기록하지 않는다. 결과에 다음을 포함한다.

- 계산한 관계와 직접 기록 여부.
- 사용한 assertion ID·revision.
- predicate/profile identity.
- 전제의 작성 출처와 evidence 현재성.
- query scope와 계산 한도.
- complete·truncated·중단 이유.
- 검증 시각과 atomicSnapshot=false.

전제·스키마·자료 접근권이 바뀌면 재계산한다. 계산 결과에 임의 confidence 확률을 붙이지 않는다. 사용자가 결과를 저장하려면 새 주장 폼에서 문구·전제·계산 출처를 확인하고 기존 writer로 채택한다.

### 12.4 불완전성과 상충

관계 없음은 거짓이 아니라 미기재다. 출처를 읽을 수 없음은 값이 틀렸다는 뜻이 아니다. 같은 predicate의 목적어가 둘이라는 이유만으로 개인의 생각 중 하나를 자동 폐기하지 않는다.

기존 literal 비교는 그대로 유지한다. 상충 가능성을 추천하는 모델을 나중에 붙여도 후보·사유·조건을 제시하는 권한만 준다. 승인 없이 주장 수정·삭제·이전 값 종료는 하지 않는다.

## 13. 조회 계약과 검색 연결

### 13.1 기존 계약을 보존하는 API 확장

현재 앱과 SDK가 공유하는 API는 다음과 같다. 정확한 타입·인자는 [SDK 계약](SWIFTPM_SDK.md)에 둔다.

| API | 입력 | 출력·경계 |
| --- | --- | --- |
| knowledgeGraphInventory / knowledgeGraphNodes | scope·종류·이름·cursor·limit | metadata·출처 상태·부분 결과, 페이지 50/최대 100 |
| knowledgeGraphNode | nodeRef·scope | 정확 ID의 기록, stored 인용은 현재성 확인 전 metadata |
| knowledgeGraphNeighborhood / knowledgeGraphRelations | nodeRef·scope·depth | 직접 기록과 제한 계산을 구분한 목록·전제 |
| knowledgeGraphPaths | 시작·끝 nodeRef·predicateIDs·maximumDepth | 경로·전제·한도·부분 결과 |
| validateKnowledgeGraph | scope | 구조 보고서, source 쓰기 없음 |
| prepareKnowledgeAssertion | 기존 입력의 v2 확장 | 기존 WikiPreparedEdit과 의존 binding |
| readKnowledgeProfile / prepareKnowledgeProfile / executeKnowledgeProfile | _ontology.md revision·정의 | 기존 문서 규칙 보존, 같은 CAS writer |
| exportKnowledgeGraphJSONLD | scope·개인 기록/파생 결과 옵션 | reified claim·검증 한계·누락 manifest |

같은 query owner가 앱·SDK·선택형 Mac provider에 결과를 제공한다. API마다 독립된 alias resolver·원문 검증기·writer·자동 재시도기를 만들지 않는다.

현재 knowledgeAnswer의 source-only 응답은 유지한다. 기존 knowledgeLookup의 기본 결과에도 개인 문장을 원문 인용처럼 끼워 넣지 않는다. 개인 지식 포함은 새 지식 조회 또는 명시 옵션으로 선택하며 원문·내 주장·계산 결과를 구별한다.

knowledgeGraphNode의 구조 조회와 readKnowledgeConcept의 엄격한 근거 조회도 구분한다. 구조 조회는 record bytes·ID·revision을 검사한 뒤 stored metadata와 별도 currentness를 반환한다. DTO 안의 저장 인용은 검증된 quotation 응답이 아니다. 앱은 이를 검증된 원문처럼 표시하지 않고 strict reader로 연다. 기록의 존재는 source 접근 실패로 지우지 않는다.

### 13.2 scope

- 자료함 ID·source admission과 개인 지식 포함 여부를 명시한다.
- sourceOnly 선택에서는 개인 개념을 찾더라도 선택 밖 evidence를 가져오지 않는다.
- 특정 문서 필터에서 문서 근거가 없는 개인 주장을 몰래 전체 자료함 결과로 확장하지 않는다.
- knowledge 화면의 전체 개인 지식 조회는 별도 허용 범위다. 개인 기록이 mentions가 없다는 이유로 사라지지 않는다.
- 다른 workspace의 recordID·predicateID·source descriptor는 참조할 수 없다.
- 잘못된 필터와 빈 결과를 전체 검색으로 바꾸지 않는다.

### 13.3 paging·한도

초기 예산은 제품 설계값이며 실측 인증값이 아니다.

| 항목 | 초기 목표 |
| --- | --- |
| 목록 기본/최대 page size | 50 / 100 |
| 이웃 기본/최대 depth | 1 / 2 |
| 두 대상 사이 경로 기본/최대 depth | 2 / 3 |
| 한 화면 관계 카드 | 기본 20, 더 보기로 page |
| 선택형 시각 지도 | 최대 30 nodes / 60 edges |
| 구조 규칙 전개 깊이 | 최대 16 |
| 한 요청의 전개 작업 | 최대 2,000, 초과는 partial |
| 반환 증명 경로 | 최대 20, 짧고 결정적인 순서 |

cursor는 scope·predicate/profile·projection generation·정렬 기준에 결속한다. 데이터가 바뀌면 expired cursor를 반환하고 처음부터 같은 범위로 다시 읽게 한다. 이미 본 페이지에 다른 계정·자료함 결과를 이어 붙이지 않는다.

SQL recursive CTE나 명시적 bounded BFS 중 코드와 query plan에 맞는 한 방식을 선택한다. 결과 LIMIT만 두고 중간 탐색은 무한히 수행하는 구현은 허용하지 않는다. 취소·전개량·깊이 제한을 내부 계산에도 적용한다.[R15]

### 13.4 검색

기존 lexical/RRF/relevance 정책을 유지한다. 지식 구조 질의는 정확한 ID·predicate·방향으로 실행하며 embedding을 필수로 하지 않는다.

새 personal label 검색은 원문 mentions 존재 조건과 분리해야 한다. 그러나 기존 source-only Concept 근거 확장에는 현재의 admitted-source 조건을 유지한다. 하나의 label 색인을 사용하더라도 consumer별 허용 범위를 명시한다.

자연어 질문을 구조 질의로 바꾸는 모델은 후속 선택 기능이다. 생성한 scope·ID·predicate를 코드가 검사하고, 자동 해결할 수 없는 동명 선택은 사용자에게 남긴다.

## 14. SQLite projection과 재구축

새 graph DB·별도 graph 서버·두 번째 SQLite 파일을 만들지 않는다. 기존 knowledge.sqlite 안의 ontology component를 version 2로 확장한다.

| 파생 구조 | 내용 |
| --- | --- |
| ontology_records | concept·assertion의 role·version·nodeKind·state·record revision·payload |
| ontology_labels | 기존 label·alias, 언어·종류·검색 구분 확장 |
| ontology_mentions | 기존 source 연결과 revision |
| ontology_edges | assertion ID·subject·predicate·object/valueField·활성/검증 상태 |
| ontology_dependencies | 기록과 endpoint·predicate 의미·source 의존 revision |
| metadata | component schema·store epoch·profile/schema fingerprint·검사 coverage |

predicate 정의의 정본은 _ontology.md이며 DB는 해석한 파생 상태만 가진다. source에 없는 관계를 색인의 오래된 행이 되살릴 수 없다.

필수 색인은 subject+predicate+state, object+predicate+state, dependency target, label+kind다. 실제 query plan으로 필요한 조합만 유지한다. 모든 컬럼 조합의 예방적 색인을 만들지 않는다.

중복은 두 수준으로 처리한다. 동일 payload의 저장은 기존 exact-content 조회·operation 관측을 재사용한다. 서로 다른 근거가 같은 관계를 말하는 경우에는 원본 Assertion들을 보존하고 projection에서만 묶어 보여준다. 묶음 key에는 predicate·방향·양쪽 ID·polarity·조건·값·단위·판본을 포함한다. 선언된 symmetric 관계에서만 endpoint 순서를 대칭 처리한다. 근거가 여러 개라는 이유로 진실 확률을 높이거나 서로 다른 조건을 합치지 않는다.

- supported schema가 다르면 해당 component만 재구축한다. 관련 없는 유효한 PDF·검색 cache를 지우지 않는다.
- 더 최신의 모르는 component는 source를 보존하고 해당 쓰기를 차단한다.
- 재구축의 shadow 상태는 같은 DB 트랜잭션/세대 안의 임시 파생 상태로 제한한다. 별도 장기 저장소를 만들지 않는다.
- 취소·프로세스 종료 시 완료되지 않은 generation을 활성으로 publish하지 않는다.
- class 계층·직접 관계·source currentness를 서로 다른 구현에서 중복 판정하지 않는다.
- 현재 knowledgeConceptInventory의 1,000개 경계는 새 graph 전체를 대표할 수 없다. 기존 API의 한도를 숨겨 바꾸지 말고 새 page API·ID 직접 조회로 큰 corpus를 처리한다.

파일 알림·mtime은 갱신의 힌트다. 반환하는 기록·인용의 현재 bytes 검사를 대체하지 않는다. 기존 source answer의 corpus 검사 계약도 성능을 이유로 조용히 약화하지 않는다. 새 지식 목록은 source를 전부 OCR하지 않고 header와 기록 상태를 먼저 보여주며, 필요한 근거를 펼치거나 추론 전제로 사용할 때 해당 원문을 검사한다.

전체 자료함 확인이 예산 안에 끝나지 않았으면 “지금 확인한 범위”와 partial을 반환한다. 과거 manifest만으로 최신 자료함 전체를 빠짐없이 검사했다고 말하지 않는다.

## 15. 저장·승인·실패·복구

### 15.1 한 개의 source writer

현재 prepareKnowledgeRecord / executeKnowledgeRecord / WikiWorkspace.execute 경로를 확장한다. 새 KnowledgeGraphStore에 source 쓰기 권한을 주지 않는다.

prepare는 다음을 묶는다.

- source scope·workspace ID.
- operationID·대상 경로·기존 revision·결과 bytes.
- 정규화하지 않은 승인 payload와 렌더링 본문.
- endpoint ID와 검토한 record revision.
- predicate 의미 digest와 준비 시 전체 schema revision.
- 실제 인용과 기존 evidence digest.
- 모델 proposal provenance가 있으면 그 입력·provider identity.

준비 입력에는 사용자가 폼에서 본 endpoint revision과 predicate 의미 digest가 있어야 한다. 준비 도중 읽은 새 정의를 사용자가 이미 검토한 정의로 간주하지 않는다. 값이 다르면 바뀐 내용을 폼에 보여주고 다시 저장하게 한다. 기계적으로 새 digest로 치환해 이전 선택을 승인하지 않는다.

execute는 같은 bindings를 다시 확인하고 기존 intent → source CAS → receipt → projection refresh를 따른다. source commit 성공 뒤 projection 갱신 실패는 source 실패로 되돌려 표현하지 않는다.

### 15.2 상태 전이

~~~mermaid
stateDiagram-v2
  [*] --> Editing
  Editing --> Prepared: 현재 입력으로 내부 준비
  Prepared --> Editing: 대상·근거·정의 변경
  Prepared --> Committing: 사용자의 저장
  Committing --> Committed: receipt 확인
  Committing --> Uncertain: 결과 확인 불가
  Uncertain --> Committed: 같은 operation 관측
  Uncertain --> NotObserved: 효과가 관측되지 않음
  NotObserved --> Editing: 초안 유지
  Committed --> [*]
~~~

Uncertain에서 execute를 자동 호출하는 선은 없다. Cancel·Back·동기화 수신은 사용자 저장을 대신하지 않는다.

### 15.3 다중 파일의 실제 한계

여러 endpoint·schema·evidence 파일을 순서대로 검사하므로 전역 원자 snapshot을 보장하지 않는다. 반환 결과에는 atomicSnapshot=false를 유지한다.

앱 actor와 파일 CAS가 외부 편집기·다른 iCloud 기기의 모든 파일을 잠그는 것은 아니다. 로컬 저장 시 유효했던 관계가 동기화 후 invalid가 될 수 있다. 그때 기록을 제거하지 않고 영향 범위를 다시 검사하여 표시·추론 권한을 조정한다.

새 관계 정의와 관계 저장을 하나의 트랜잭션처럼 약속하지 않는다. 관계 저장 직전에 schema revision이 다르면 재준비한다. 승인한 내용이 바뀌지 않은 경우에도 기존 operation 관측을 건너뛰어 새 operation을 만들지 않는다.

### 15.4 삭제·이동·철회

- 개념 이동·이름 변경은 stable ID를 유지한다.
- 참조 중인 개념·predicate 삭제는 영향 수와 연결을 보여준다.
- 기본 동작은 retired로 보존하여 과거 기록을 읽을 수 있게 한다.
- 사용자가 파일을 외부에서 지우면 dangling reference로 표시하고 해당 전제로 계산하지 않는다.
- source가 지워졌다고 사용자가 작성한 개념·개인 문장을 지우지 않는다.
- projection 재구축·cache 삭제는 지식 record 삭제를 의미하지 않는다.
- 여러 파일 자동 병합과 cascade source 삭제를 추가하지 않는다.

## 16. 모바일 실행·오프라인·다중 기기

### 16.1 실행

기본 버전은 foreground에서 필요한 범위를 준비하고 중단 가능한 작은 단위로 실행한다. 상시 추출·주기적 거버넌스 worker는 없다.

큰 준비는 explicit 사용자 작업으로 시작한다. 필요성이 실측된 경우에만 BGContinuedProcessingTask 등의 현재 지원 API를 검토한다. OS가 취소·종료할 수 있으므로 checkpoint와 재개 계약은 유지한다. background API를 붙였다는 이유로 작업 완료를 보장하지 않는다.[R14]

- 목록·이웃·구조 질의는 모델을 로드하지 않는다.
- 모델·OCR session은 기존 releaseResources 수명에 맞춘다.
- 취소 뒤 실제 task가 끝나기 전에 같은 writer 작업을 새로 시작하지 않는다.
- memory warning·background 전환 때 layout·파생 cache를 먼저 정리한다.
- 사용자 source와 operation receipt는 메모리 정리 대상으로 취급하지 않는다.

### 16.2 오프라인

다운로드된 source와 개인 기록의 작성·관계 질의는 네트워크 없이 동작한다. iCloud placeholder나 원격 provider가 필요한 기능만 unavailable로 표시한다. 자료 하나가 내려받아지지 않았다는 이유로 개인 개념 전체를 사용 불가로 만들지 않는다.

로컬 저장은 해당 기기에 commit됐다는 뜻이다. 다른 기기 수신·iCloud 업로드 완료와 별도 상태로 표현한다.

### 16.3 개인의 여러 기기

- canonical record와 _ontology.md는 기존 파일 동기화 대상이다.
- SQLite·모델 cache·로컬 operation receipt·초안은 기존 보존 범위를 따른다.
- 같은 ID의 파일 내용이 충돌하면 기존 file conflict 경로를 사용하고 의미를 자동 선택하지 않는다.
- 다른 ID로 생긴 같은 이름의 개념을 timestamp나 embedding으로 합치지 않는다.
- schema 변경 후 새 predicate를 아직 받지 못한 기기는 pending reference로 표시한다.
- 계정 변경·자료함 전환 시 모든 query·draft·cursor·원문 snapshot이 이전 scope에 결속된 상태로 남아 새 계정에 노출되지 않게 한다.
- 한 기기의 receipt가 다른 기기의 저장 성공을 인증한다고 가정하지 않는다.

새 CRDT·새 sync 서비스·별도 계정 체계는 이 계획에 없다.[R5]

## 17. AI의 역할과 비용 경계

AI를 초기 핵심 온톨로지의 필수 의존성으로 삼지 않는다. 기존 읽기 전용 추출 provider는 실제 반복 작업이 확인될 때 확장한다.

허용할 후속 기능은 선택한 자료에서 개념·관계·정의 초안을 만드는 일, 동명 후보 설명, 저장한 구조를 근거로 한 설명 초안이다.

- 입력에는 사용자가 허용한 bounded 원문·ID·predicate 정의만 제공한다.
- writer·workspace URL·파일 reader·스키마 변경 도구를 전달하지 않는다.
- 응답의 recordID·predicateID·scope·형식·인용을 코드가 검사한다.
- 모델이 class·동일 개체·전이 규칙을 새로 확정하지 못한다.
- 후보 하나를 읽는 것이 아니라 전체 자료를 자동 채택하는 “승인 모두”를 기본 흐름으로 만들지 않는다.
- 원격 provider 사용은 해당 데이터 전송을 선택했을 때만 수행한다.
- 후보·token·호출 예산은 실제 선택 provider에 결속한다. Utopia의 임계값·일일 예산·벤치 수치를 복사하지 않는다.
- 모델이 없거나 실패해도 직접 작성·관계 탐색·제한 추론은 유지된다.

기본 LLM 모델 신규 번들·서버 설치·자동 다운로드는 현재 구현계획에 포함하지 않는다.

## 18. 데이터 이동성과 표준 경계

### 18.1 기본 보존

기존 자료함 ZIP은 canonical Markdown·원본을 보존하는 기본 이동 경로다. 지식 record가 내부 cache에만 남지 않게 한다. ZIP이 기기별 draft·receipt까지 모두 보관한다는 뜻은 아니며 현재 보존 계약을 유지한다.

### 18.2 JSON-LD export

CQ15를 위해 현재 읽을 수 있는 선택 지식을 JSON-LD로 내보내는 읽기 전용 경로를 제공한다.[R16][R17]

- node·assertion·predicate를 stable IRI로 변환한다.
- 조건·판본·개인 작성·source 상태가 있는 주장은 reified claim 자원으로 내보낸다.
- “이 개인이 이 관계를 채택했다”와 “관계가 무조건 참이다”를 구별한다.
- 기본 export는 source/review 정보를 버린 일반 SPO triple을 주장하지 않는다.
- broader/subclassOf/instanceOf에 대응하는 표준 용어는 지원 의미가 맞는 부분에서만 사용한다.
- subjectKinds/objectKinds를 OWL domain/range로 자동 출력하지 않는다.
- supports/challenges를 증명·논리 부정의 표준 공리로 바꾸지 않는다.
- 개인 기록에서 인용한 원문이 있다는 이유로 생성 record를 독립된 primary evidence로 다시 내보내지 않는다.
- 계산한 결과는 선택 옵션으로 포함하며 rule·전제·partial을 표시한다.
- context는 export 안에 넣고 remote @context/@import·외부 ontology를 네트워크에서 로드하지 않는다.
- 로컬 절대 경로·계정 식별자·provider 비밀정보는 내보내지 않는다.
- 현재 source 접근이 필요한 항목을 읽지 못하면 누락·한계를 manifest로 알린다.

본문 byte offset을 표준 TextPositionSelector로 그대로 출력하지 않는다. 해당 표현의 Unicode 위치로 변환하거나 DataPositionSelector/명시된 Folio extension을 사용한다. PDF/OCR은 producer와 원본 revision을 보존하며, 일반 소비자가 같은 OCR을 재현할 수 있다고 약속하지 않는다.[R11]

초기 범위는 정해진 export profile이다. 임의 RDF·OWL·JSON-LD를 입력받아 완전 복원하는 importer와 전체 OWL/SHACL conformance는 후속 계약으로 남긴다. 기본 ZIP 복원과 같은 버전 record 재읽기는 반드시 검증한다.

## 19. 호환·이관·불필요한 레거시 방지

### 19.1 source record

- v1 Concept·Assertion·OCR migration과 현재 영수증은 그대로 읽는다.
- v1 accepted·quoted 규칙은 완화하지 않는다.
- 새 개인 작성·binary 관계는 v2에서만 표현한다.
- 기존 source를 처음 열거나 검색할 때 일괄 변환하지 않는다.
- v1 기록에 v2 필드가 실제 필요할 때 대상 파일 한 개를 검토·CAS 저장한다.
- ID·원문 인용·OCR producer·이전 receipt는 변경하지 않는다.
- 단순 bytes 변경과 의미 변경을 구분하고 body consistency를 보존한다.

### 19.2 API·operation

기존 public API를 삭제하거나 기본 결과 의미를 바꾸지 않는다. 버전별 parsing은 같은 codec·같은 writer 안의 제한된 경계로 둔다. operation v2에 필요한 dependency/schema binding을 추가하되, 기존 operation v1의 해석과 결과 관측은 유지한다.

별도 V2GraphService·두 번째 승인 token 저장소·병렬 legacy DB를 만들지 않는다. 공통 의미 검사·본문 renderer·source 검증은 실제 중복이 생긴 곳만 공유한다.

### 19.3 구버전 앱

현재 배포된 바이너리에 새 write fence를 소급할 수 없다. 구버전은 v2 typed record를 지원하지 않더라도 raw file 편집이나 기존 _ontology.md 저장을 수행할 수 있다.

따라서 출시 때 다음을 실제로 검증한다.

- 새 앱은 모르는 record/profile을 보존하고 해당 의미 쓰기를 거부한다.
- 구버전 index reset을 store epoch가 감지하고 새 component를 재구축한다.
- 새 기능을 쓰는 자료함을 여러 기기에서 편집할 때 지원 앱 버전 안내를 한 번 제공한다.
- 소스 ZIP을 보존한 상태에서 버전 전환·충돌·복원 fixture를 검사한다.

이 안내를 매 저장마다 확인하는 프로세스로 만들지 않는다. 사용자 데이터 보존을 위한 제한된 codec 호환과 미사용 구현을 무기한 유지하는 것은 구분한다. 향후 제거는 실제 소비자·이관 완료 근거가 있을 때만 한다.

## 20. Utopia에서 차용하는 것과 차용하지 않는 것

| 대상 | 최종 적용 | 구체적 범위 |
| --- | --- | --- |
| 원문 표현과 해석의 분리 | 설계 차용 | 원문 Evidence·직접 작성 Assertion·계산 결과 분리 |
| 관계 자체의 출처·조건 | 설계 차용 | 기존 Assertion의 binary form |
| 작은 의미 단위로 판단 재사용 | 제한적 참고 | predicate 정의·semantic digest·고정 규칙 |
| 질문으로 어휘의 필요성 판단 | 적용 | CQ01–CQ15와 사용자 과업 기준 |
| 판단·후속 작업의 전달 일관성 | 기존 기반 재사용 | Folio CAS·intent·receipt·파생 갱신 |
| pure reasoning 경계 | 적용 | I/O 없는 검증·bounded 규칙 함수 |
| bitemporal 자동 상태 교체 | 초기 제외 | 개인 주장 공존·조건·판본을 우선 |
| 자동 개체 병합·거버넌스 | 제외 | 동명 선택과 명시 변경 유지 |
| bulk 문서의 자동 graph 쓰기 | 제외 | 모델은 draft만 반환 |
| 열린/타입화 그래프 서버 | 제외 | 기존 record + projection으로 구현 |
| Postgres·Tantivy·웹 콘솔 | 제외 | 현재 SQLite·SwiftUI 경계 유지 |
| 기업 연결기·RBAC·SSO·SQL BI | 제외 | 개인용 핵심 결과와 관계없음 |
| 전체 ontology pack | 제외 | 필요한 기본 predicate와 사용자 정의만 |
| confidence·검색 임계값 | 복사하지 않음 | 현재 모델·정책 identity 유지 |
| 미구현 action sender·simulation | 차용 대상 없음 | 개인 온톨로지의 완료 조건과 분리 |

Utopia의 타입화 graph가 원문 진술과 binding에서 계산된다는 점은 [materialize 구현][U1]으로 확인했다. 그러나 그 서비스의 DB·모델·후속 job을 가져와야만 같은 원칙을 적용할 수 있는 것은 아니다. 이 계획의 차용은 아이디어·경계 수준이며 Utopia 코드를 복사하지 않는다.

## 21. 구현 파일과 책임

“신규” 파일은 이번 작업에서 추가했다. 기존 reader·writer·source-only 검색과 같은 역할을 하는 별도 엔진은 만들지 않았다.

| 위치 | 구현 변경 |
| --- | --- |
| Vendor/KnowledgeKit/Sources/KnowledgeKit/WikiOntology.swift | 기존 문서 규칙을 보존하고 knowledge profile 해석·fingerprint 추가 |
| Vendor/KnowledgeKit/Sources/KnowledgeKit/WikiOntologyRecord.swift | 기존 raw metadata·미래 필드 보존, role별 v1/v2는 Apple record codec |
| Vendor/KnowledgeKit/Sources/KnowledgeKit/WikiKnowledgeGraphTypes.swift — 신규 | nodeKind·NodeRef·predicate·query/validation 결과의 순수 타입 |
| Vendor/KnowledgeKit/Sources/KnowledgeKit/WikiKnowledgeGraphRules.swift — 신규 | 제한 규칙·순환·예산·설명 경로의 pure 계산 |
| Vendor/KnowledgeKit/Sources/KnowledgeKit/ProjectionDatabase.swift | ontology component v2·epoch·필요 색인 |
| Vendor/KnowledgeKit/Sources/KnowledgeKit/WikiOntologyProjection.swift | 기록·관계·의존성 projection 및 bounded 조회 |
| Vendor/KnowledgeKit/Sources/KnowledgeKitApple/WikiKnowledgeConcepts.swift | 개인 Concept·nodeKind·조회 상태 |
| Vendor/KnowledgeKit/Sources/KnowledgeKitApple/WikiKnowledgeAssertions.swift | text/binary·unquoted·provenance·revises 계약 |
| Vendor/KnowledgeKit/Sources/KnowledgeKitApple/WikiKnowledgeRecords.swift | 같은 writer의 dependency binding·v2 renderer·status |
| Vendor/KnowledgeKit/Sources/KnowledgeKitApple/WikiKnowledgeGraphQuery.swift — 신규 | source admission과 순수 graph query를 조합, 쓰기 없음 |
| Vendor/KnowledgeKit/Sources/KnowledgeKitApple/WikiKnowledgeGraphWrites.swift — 신규 | profile·endpoint 검토와 기존 writer binding |
| Vendor/KnowledgeKit/Sources/KnowledgeKitApple/WikiKnowledgeGraphExport.swift — 신규 | inline-context JSON-LD·reified claims·누락 manifest |
| Vendor/KnowledgeKit/Sources/KnowledgeKitApple/WikiKnowledgeConceptLookup.swift | personal 탐색과 source-only 근거 확장의 허용 범위 구분 |
| Vendor/KnowledgeKit/Sources/KnowledgeKitApple/WikiKnowledgeQuery.swift | 기존 answer/lookup 계약 유지, graph 결과 조합 지점 |
| Sources/FolioCore/FolioSession.swift·FolioTypes.swift | 호스트 수명·scope·busy·새 조회 façade |
| Sources/FolioUI/WikiIOSRootView.swift·WikiRootView.swift·WikiWindowState.swift | 지식/자료 목적지·typed route·복귀 |
| Sources/FolioUI/FolioKnowledgeConceptView.swift·FolioKnowledgeAssertionView.swift | 기존 인용 작성 경로 유지 |
| Sources/FolioUI/FolioKnowledgeHomeView.swift·FolioKnowledgeDetailView.swift·FolioKnowledgeRelationView.swift — 신규 | 개인 작성·관계 폼·paged 목록·상세·원문 복귀 |
| Sources/FolioUI/FolioDraftRepository.swift 및 SDK recovery owner | 같은 복구 체계의 지식 초안 variant |
| Sources/FolioSDKUI | FolioCore만 의존하는 선택형 지식 화면 |
| MacIntegration/Sources/FolioProvider | 필요 read 계약만 같은 core 결과에 연결, 신규 MCP 서버 없음 |
| Tests/FolioKnowledgeTests·FolioCoreTests·FolioUITests·FolioDeviceUITests | 기존 test target에서 의미·저장·모바일 회귀 추가 |
| Tools/SearchEvaluation | 합성 corpus의 bounded 질의·성능 측정만 필요 범위에서 확장 |

Vendor/KnowledgeKit는 현재 실제 컴파일되는 제품 소스다. 변경 시 [Vendor 고지](../Vendor/README.md)와 SNAPSHOT.json의 기존 provenance/checksum 정책을 따른다. 조사 기록이나 별도 계획서를 그 안에 추가하지 않는다.

## 22. 구현 순서와 단계별 완료

P1–P3의 코드와 핵심 회귀를 구현했다. P4의 JSON-LD·ZIP 왕복은 구현·검증했으며, 실기기 성능·VoiceOver·iCloud 다중 기기 실측은 미확인이다. 단계별 기준을 제품 품질의 자동 인증으로 취급하지 않는다.

| 단계 | 결과·의존성 | 구체 작업 | 종료 기준 |
| --- | --- | --- | --- |
| P1 | 개인 작성·의미 계약. 기준 revision 고정 후 시작 | v2 codec·개인 Concept·nodeKind·predicate profile·unquoted/provenance·writer binding·v1 보존 fixture | CQ01–03, quoted 검증 불변, 한 파일 CAS·uncertain 회복 통과 |
| P2 | 한 개 관계를 모바일에서 저장하고 다시 읽음. P1 필요 | ontology 정의 준비·binary Assertion·projection v2·지식 목적지·관계 폼·목록/상세·초안 | CQ04–05·08·10–12, 모델·서버 없이 실행 |
| P3 | 구조가 실제 질문에 답함. P2 필요 | bounded 이웃/경로·네 가지 규칙·증명·scope·stale/순환/분기 처리·SDK 연결 | CQ06–07·09·13–14 및 음성·조건 반례 통과 |
| P4 | 이동성과 모바일 품질. P3 필요 | JSON-LD export·ZIP 재읽기·다중 기기 충돌·구버전 경계·기기 성능·AX | CQ15, 데이터 유실·scope 유출 0, 아래 공개 기준 충족 |
| 선택 후속 | 실제 반복 작업이 있을 때 | 기존 provider의 관계 draft·제한된 설명 초안, 필요 시 선택형 작은 지도 | 핵심 과업을 악화시키지 않으며 독립 평가 통과 |

P1만 끝난 상태를 “개인용 온톨로지 완료”로 배포 설명하지 않는다. P2–P3에서 typed 관계·질의·설명이 동작해야 한다. P4를 건너뛰고 실제 모바일·동기화 품질을 검증했다고 표시하지 않는다.

각 단계에서 구현이 바뀐 파일과 계약에 맞는 좁은 검증부터 실행한다. 이미 통과한 무관한 suite를 반복 실행하거나 단계마다 새로운 검토 문서·승인 회의를 만들지 않는다. 작업 기록은 기존 검증·릴리스 체계만 사용한다.

## 23. 요구사항과 검증 증거

| 요구 ID | 요구 | 검증 증거 |
| --- | --- | --- |
| FO01 | 외부 자료 없는 개인 개념·생각 | v2 codec + 저장·재실행 + 화면 |
| FO02 | 개념·클래스·개별 대상 분리 | positive/negative endpoint fixture |
| FO03 | 의미 있는 directed 관계 | binary codec·방향·문장 UI |
| FO04 | 근거·작성·채택 분리 | source-backed/personal/model 조합 fixture |
| FO05 | 원문 검사 보존 | 기존 PDF/UTF-8/OCR 반례 + v2 저장 |
| FO06 | 정의 변경의 영향 제어 | schema 변경 중 prepare/execute/조회 fixture |
| FO07 | bounded 구조 질의·추론 | 전제·상위 분류·비전이 반례·cap |
| FO08 | 자료 범위·계정 유지 | cross-workspace·선택 자료·전환 중 await |
| FO09 | 불확실한 저장의 중복 방지 | intent/receipt/응답 유실·동일 operation 관측 |
| FO10 | 모바일 중단·복귀·초안 | 강제 종료·Back·키보드·원문 anchor |
| FO11 | 다중 기기·외부 편집 | 충돌·순환·broken reference·분기 |
| FO12 | 기존 데이터·public API 보존 | v1 corpus·기존 operation·source-only 응답 |
| FO13 | 데이터 이동 | ZIP 복원·export profile 구조 검사 |
| FO14 | 자원·접근성·실행 품질 | 실제 iPhone·iPad 창·VoiceOver·측정 |

테스트는 상태를 그대로 따라 쓰는 확인보다 잘못된 의미·권한·중복 효과를 잡는 반례에 집중한다.

### 23.1 반드시 포함할 반례

- 같은 label의 두 개념을 자동 병합하지 않는다.
- concept broader를 class subclassOf로 사용하지 않는다.
- A related B, B related C에서 A related C를 만들지 않는다.
- A supports B, B supports C에서 논리적 A supports C를 만들지 않는다.
- negated·unspecified의 instanceOf/subclassOf를 긍정 분류의 전제로 쓰지 않는다.
- 조건 또는 판본이 붙은 타입 관계를 무조건적 closure에 사용하지 않는다.
- 미기재·원문 접근 실패를 거짓이나 상충으로 표시하지 않는다.
- 모델이 userAuthored·accepted·임의 predicate·선택 밖 ID를 반환해도 그대로 저장하지 않는다.
- 개인 주장을 primary-source quotation으로 반환하지 않는다.
- source 재인용 노트를 새 독립 근거로 증식시키지 않는다.
- schema·endpoint·PDF가 모델 await 또는 저장 준비 사이 바뀌면 옛 판단을 publish하지 않는다.
- 다른 기기의 A→B/B→A 동시 생성 후 원문을 삭제하지 않는다.
- source commit 직후 receipt 응답을 잃어도 새 관계 파일을 하나 더 만들지 않는다.
- projection reset·이전 앱 실행 후 canonical 기록으로 재구축한다.
- Unicode 정규화·한국어 IME·수치 부호가 바뀐 문구를 같은 exact quote로 채택하지 않는다.
- 내보낼 때 UTF-8 bytes를 Unicode 문자 위치로 오인하지 않는다.

### 23.2 공개 품질 기준

안전·정합성 기준은 필수다. 성능·사용성 수치는 초기 목표이며 실측 후 조정 근거를 같은 검증 기록에 남긴다.

| 항목 | 목표·측정 조건 |
| --- | --- |
| 잘못된 인용·scope 유출·중복 commit | 반례 fixture에서 0 |
| 핵심 과업 | CQ01–CQ15의 관측 결과 충족 |
| 모델 없는 동작 | 네트워크 차단·provider 미설정으로 CQ01–CQ14 수행 |
| 탐색 지연 | warm 일반 노드 상세 P95 200ms, 기본 이웃 질의 P95 500ms 목표 |
| corpus | 합성 소형 500 nodes/2,000 assertions, 확장 5,000 nodes/20,000 assertions |
| 준비 비용 | cold scan·source 검증·OCR·graph query를 별도로 측정 |
| 메모리 | graph 탐색의 추가 peak 30MiB 목표; OCR/모델 사용 구간과 분리 |
| UI 응답 | 입력·Back·scroll이 준비/계산에 막히지 않음; main actor 동기 전개 금지 |
| 종료·복귀 | 편집·의미·선택·인용 위치가 유지되고 저장 여부가 정확함 |
| 접근성 | 실제 VoiceOver 발화와 초점 복귀, 큰 글자·키보드에서 완료 가능 |
| 개인 정보 | 기본 로그·벤치 결과에 원문·개인 문장·절대 경로를 수집하지 않음 |

최소 지원 범위의 실제 iPhone과 사용 가능한 iPad 창 크기를 기준으로 측정한다. 기기·OS·build configuration·corpus·warm/cold·foreground 상태를 기록한다. Simulator·Mac 수치를 실제 iPhone 성능으로 승격하지 않는다.

사용성은 같은 자료와 질문으로 현재 흐름과 새 흐름의 완료·오류·소요를 비교한다. 사용자에게 불필요한 관계를 많이 생성하도록 요구해 성공률을 높이지 않는다. 반복 사용 관찰 전 학습 효과·생산성 향상·사용자 선호를 완료 사실로 쓰지 않는다.

## 24. 완료 판정과 범위 제한

핵심 완료는 다음 세 과업이 모바일에서 모두 성립할 때다.

1. **내 개념 만들기:** 자료가 없어도 내 개념과 정의를 저장하고 같은 ID로 다시 찾는다.
2. **의미로 연결하기:** 관계 뜻·방향·조건·출처를 보존해 연결하고, 자료의 근거와 내 생각을 구별한다.
3. **구조로 다시 쓰기:** 관계·분류·제한된 경로를 따라 필요한 지식을 찾고 그 연결과 계산의 이유를 확인한다.

동시에 현재 원문 검증·CAS·receipt·scope·계정·기존 source-only API의 회귀가 없어야 한다.

이 범위에 필요 없는 기업 운영 기능, 전체 그래프 캔버스, 자동 병합, 상시 AI 처리, SPARQL 서버, 전체 OWL/SHACL 엔진, 별도 sync·계정·승인 프로세스는 추가하지 않는다. 필요한 의미 모델의 구현을 “과도한 복잡성 방지”라는 이유로 다시 유보하지도 않는다.

## 25. 이번 구현의 검증과 미확인

### 방향·연구 검토

- 개인용 목표를 현재 코드 및 원 논문·공식 표준·Apple/SQLite 문서와 대조했다.
- PKG 연구 의제, 개념지도 연구, 규범 표준, Folio 설계 선택의 증거 수준을 구분했다.
- Utopia는 고정 커밋의 기존 조사와 materialize 원문을 재확인했다.
- 개인 업무의 반복 빈도·사용자 선호·학습 효과는 미확인이다.

### 코드·계약 검토

- v2는 기존 raw metadata와 공통 prepare/execute/status를 사용한다. source-only 답변·v1 quoted 검사는 유지했다.
- 첫 profile 저장과 관계 저장은 두 commit이다. 각각 실행 전 같은 계정·자료함의 복구 repository에 operationID를 보존한다.
- 저장 결과 관측 뒤 generation·복구 scope를 다시 검사한다. 다른 자료함의 초안이나 미확정 저장을 삭제하지 않는다.
- 과거 profile commit은 현재 schema revision과 분리해 관측·소비한다. 현재 정의가 바뀌었으면 새 검토가 필요하지만 완료된 복구 항목이 다음 저장을 영구 차단하지 않는다.
- 제출 전의 expectedRevision도 보존한다. intent가 없고 원문이 그 이전 revision 그대로일 때만 미실행으로 판정하며, 불확실한 실행은 다시 실행하지 않는다.
- metadata 목록과 검증된 quotation 응답을 구별한다. 추론·export는 마지막 await 이후 사용한 원문과 endpoint를 strict reader로 다시 검사한다.
- 관계 쓰기는 관련 연결성분만 검사한다. 무관한 자료 수가 많다는 이유로 전체 2,000회 예산을 먼저 소진하지 않는다.
- 기본 목록은 50개/최대 100개, 스캔 2,000개마다 cursor를 이어 간다. export는 최대 32,768개와 256MiB를 적용하며 한도·오류를 완전한 결과로 표시하지 않는다.
- 목록 조회의 작업 ID에 실제 자료함 접근 준비 상태도 포함한다. generation·snapshot이 먼저 갱신되고 private draft admission이 뒤에 끝나도 목록을 다시 읽으며, 접근 철회 때 결과를 비운다.
- source ZIP은 32,768 files/65,536 entries로 개인 corpus를 수용하며, 기존 256MiB·경로·심볼릭 링크·확장 크기 검사는 유지한다.
- Vendor snapshot의 원 출처 해시는 유지하고 adaptations 해시만 실제 변경 파일에 맞췄다. lockfile·모델·새 패키지 의존성은 바꾸지 않았다.

### 핵심 실행 검증

2026-12-03, Xcode Swift 6.4.2/macOS 개발 환경에서 아래만 실행했다. 결과는 이번 작업 트리에 대한 것이며 과거 릴리스 결과를 재사용하지 않았다.

| 검증 | 결과 | 실제 확인한 경계 |
| --- | --- | --- |
| KnowledgeGraphRules / Query / PersonalKnowledgeWorkflow / 기존 Concept·Assertion model·workflow | **31개 통과** | 의미 digest, domain/range, 계층·사례, 비전이, 조건·음성, 순환, stale review, v1 인용, CAS·receipt, 선택 scope, 전체 export·ZIP 왕복 |
| KnowledgeDraftRecovery / KnowledgeNote | **18개 통과** | 직접 작성·관계 폼의 model 저장, 재시작 operation 관측, 더 편집한 초안 보존, 계정 분리, 손상·용량 실패 보존, 기존 PDF·Markdown 인용 열기 |
| 최종 source gate 변경 후 KnowledgeGraphQuery | **6개 재통과** | 목록/정확 ID/cursor, stale 인용 누락, source-only 분리, 2,001개 자료 뒤의 노드·전체 export, v2 ZIP 왕복 |
| 최종 복구·형식 전환 반례 | **3개 통과** | intent 없는 이전 revision의 재저장, 완료된 profile 복구 뒤 다른 기기 편집, node→valueField 전환 시 이전 endpoint 제거 |
| FolioUI / FolioSDKUI macOS 빌드 | **통과** | 최종 root navigation·새 화면·SDK façade 타입 검사 |
| iOS arm64 Simulator 대상 빌드 | **통과** | FolioIOS·확장·최종 공유 writer·화면 컴파일/링크, 실제 앱 조작은 별도 |
| iPhone 17e / iOS 27.2 Simulator 직접 조작 | **핵심 흐름 확인** | 개인 정의 저장·종료 후 초안 복귀·재실행 목록, class/individual 작성, 두 typed 관계 저장, 상위 분류 계산과 두 전제 펼치기 |

고유 핵심 테스트 **52개가 통과**했다. 기본 필터는 “KnowledgeGraph|PersonalKnowledgeWorkflowTests|KnowledgeConceptTests|KnowledgeAssertionModelTests|KnowledgeAssertionWorkflowTests|KnowledgeDraftRecoveryTests|KnowledgeNoteTests”였다. 마지막 조회 변경에는 KnowledgeGraphQueryTests 6개만 다시 실행했고, 최종 복구·형식 전환에는 해당 반례 3개를 실행했다. 무관한 전체 suite·모델 평가·기기 매트릭스는 반복하지 않았다.

직접 조작은 일반 로컬 자료함에서 수행했다. 개인 개념의 ID는 699bcaf6-896a-4b6d-b421-13702bceeb7c로 저장·재열기를 확인했다. “학습 → 상위 분류 → 활동”, “실험 → 사례 분류 → 학습”을 작성한 뒤 “실험 → 사례 분류 → 활동”이 계산 결과로 표시되고 두 원래 관계가 계산 근거로 펼쳐지는 것을 확인했다. 캡처는 이번 실행의 /tmp/folio-mobile-reopened.png, /tmp/folio-mobile-relation-view.png, /tmp/folio-mobile-proof.png에 남겼다.

추가 XCTest UI 자동화는 선택자 문제와 Simulator의 긴 애니메이션·자동화 연결 대기 때문에 통과로 계산하지 않았다. 해당 임시 테스트와 test plan 변경은 제거했다. 전역 Xcode·접근성 설정을 바꾸지 않고 설치된 UI 도구에 작업별 developer directory를 전달해 직접 조작했다. 이 확인으로 실기기 성능이나 전체 접근성을 인증하지 않는다.

### 이번에 확인하지 않은 것

실제 iPhone/iPad 조작·VoiceOver 발화·한국어 IME·Dynamic Type·성능 P95/peak memory·iCloud 다중 기기 실동기화·완전 오프라인 기기 조작은 **NOT_RUN**이다. Simulator 대상 컴파일이나 Mac 회귀 결과를 이 항목의 성공으로 승격하지 않는다. 새 모델 학습·자동 관계 생성·전체 그래프 캔버스는 핵심 구현 범위에 넣지 않았다.

## 26. 코드 검토에서 확인한 차이와 보완 구현계획

2026-12-03 후속 코드 검토에서 확인한 다섯 차이를 이번 작업의 범위로 고정했다. 방향 분석이나 전체 기능 재작성은 반복하지 않았다. 아래 계약을 먼저 작성한 뒤 구현했으며, 완료 결과와 실행 근거는 이 절 끝에 기록한다.

### 26.1 보존할 경계와 순서

1. 이 절에서 입력·상태·실패·완료 조건을 먼저 확정한다.
2. 기존 workspace identity로 export ID를 분리한다.
3. 기존 문서 메타데이터에서 노드별 관계 후보를 선택하고 기존 reader·규칙 계산에 연결한다.
4. 기존 writer에서 상태만 철회하는 계약을 닫고 개인 작성 폼의 상태 보존을 연결한다.
5. 상세 화면은 조회 결과를 직접 사용하고, 편집 불가능한 종류 선택과 긴 목록을 정리한다.
6. 변경된 계약의 반례만 실행하고 공유 화면의 빌드를 확인한다. 무관한 전체 테스트와 실기기 매트릭스는 반복하지 않는다.

하나의 파일은 한 작성자가 수정한다. export, 조회, 상태·화면을 분담해도 부모 작업이 계약과 통합을 책임진다. `_workspace.md`·기존 지식 Markdown이 정본이다. 새 그래프 서버, 정본 DB, 승인 화면, 재시도 엔진, 모델 호출, 외부 전송을 추가하지 않는다. 기존 source-only 검색·인용 검증·계정/자료함 경계·CAS·receipt·미확정 저장 복구를 유지한다.

### 26.2 B1 — 자료함별 JSON-LD 식별자

**현재 차이:** 노드 IRI가 종류와 recordID만 포함한다. 다른 자료함의 같은 recordID와 사용자 정의 predicateID가 외부 결합에서 같은 대상으로 취급될 수 있다.

**입력·소유자:** `WikiWorkspace.workspaceID`가 유일한 namespace 권한자다. `_workspace.md`에 보존된 UUID를 사용하며 경로·계정·knowledgeScopeID는 내보내지 않는다.

- IRI는 `urn:folio:workspace:<소문자 UUID>:` 아래에서 knowledge 종류/recordID, evidence ID, predicate ID, derived ID, manifest를 구분한다.
- 노드 정의와 subject/object/concepts/revises/proof/citationEvidence/UnavailableEvidence 등 내부 참조는 같은 formatter를 사용한다.
- predicate의 export IRI도 자료함별로 만든다. 원래 predicateID는 별도 값으로 보존하고 표준 대응 URI만 외부 URI로 유지한다.
- 같은 자료함의 반복 export와 기존 ZIP 복원은 같은 IRI를 만든다. 기존 ZIP identity 정책을 바꾸지 않는다.
- Markdown recordID·predicateID·quote bytes를 수정하지 않는다. 과거의 namespace 없는 export를 자동 병합하거나 같은 대상으로 추정하지 않는다.
- export는 읽기 전용이다. stale evidence 생략·누락 manifest·조건부 주장의 reification·출력 용량 제한은 유지한다.

**완료:** 서로 다른 두 자료함에 같은 recordID/predicateID가 있어도 IRI가 다르고, 같은 자료함에서는 안정적이며, 모든 내부 참조가 해당 정의를 가리킨다. ZIP 복원 전후 namespace가 같다.

### 26.3 B2 — 전체 문서 앞부분에 종속되지 않는 관계 조회

**현재 차이:** 일반 문서까지 앞쪽 2,000개 스캔 예산을 소비한다. 정확 ID로 찾은 노드도 관계가 뒤쪽에 있으면 같은 prefix만 반복해서 읽는다.

**수정 소유자:** 기존 Markdown parser의 재구축 가능한 문서 메타데이터와 `WikiWorkspace`의 graph reader다. 새로운 source writer나 graph store는 만들지 않는다.

- parser가 기존 `folio_ontology_record`에서 역할·binary endpoint·관련 conceptID·revises만 작은 내부 메타데이터로 보존한다. 인용 본문·비밀 정보·새 의미를 추가하지 않는다.
- 캐시 parser metadataVersion을 올려 이전 캐시는 기존 재파싱 경로로 갱신한다. 정본 Markdown 스키마는 바꾸지 않는다.
- 선택 노드와 연결된 binary 주장·양 endpoint·관련 개인 문장·개정 분기 후보를 결정적인 순서로 고른다. 일반 문서와 무관한 지식 노드는 선택 관계의 읽기 예산을 소비하지 않는다.
- neighborhood/relations/paths는 같은 후보 선택과 strict reader를 사용한다. 후보 메타데이터만으로 관계를 사실이나 계산 전제로 승인하지 않는다.
- 노드와 후보 record의 bytes/revision, predicate 의미, source scope, endpoint, 원문 현재성은 기존 gate에서 재검사한다. suspension 이후 마지막 검사를 유지한다.
- 후보 record 수·bytes·전개 횟수·깊이의 기존 한도를 유지한다. 실제로 연결된 후보가 한도를 넘거나 메타데이터를 해석하지 못하면 partial/진단을 반환한다. 부분 조회로 전체 projection을 교체하지 않는다.
- 상위 분류 계산의 최대 깊이 16, 이웃 1–2, 경로 1–3, 규칙 전개 최대 2,000은 유지한다. 별칭·이름 유사도로 endpoint를 합치지 않는다.
- node-scoped 결과의 inventory는 그 조회에서 확인한 후보 범위다. 앱 상세는 부모 목록의 전역 prefix 대신 이 inventory를 사용한다. 전역 목록 cursor와 정확 ID API는 기존 계약을 유지한다.
- profile이 없는 개인 대상·문장 조회는 읽기 전용 기본 규칙으로 빈 관계/관련 문장을 반환하며 `_ontology.md`를 만들지 않는다. 기존 binary 기록의 schema binding 요구나 해석 불가능한 profile의 진단은 완화하지 않는다.

**완료:** 앞에 일반 문서 2,001개 또는 무관한 개인 노드 2,001개가 있어도 뒤쪽 노드의 실제 직접 연결과 상위 분류/경로를 읽는다. sourceOnly·문서 필터·stale 전제 배제·부분 상태는 유지한다. 캐시가 없는 첫 조회에도 동작해야 한다.

### 26.4 B3 — 상태 보존과 한 동작 철회

**현재 차이:** 개인 개념·문장·관계 편집이 기본 `accepted`를 사용해 `retired`를 되살릴 수 있다. 메뉴에 철회가 없으며, 일반 writer의 외부 현재성 요구를 그대로 적용하면 이미 끊긴 관계를 철회하지 못한다.

- 새 개인 기록만 기존 accepted 기본값을 쓴다. 기존 기록의 일반 수정은 own revision으로 읽은 state를 보존한다. UI에 state 선택기를 추가하지 않는다.
- 철회는 기존 record의 ID·본문·labels·정의·provenance·endpoint·predicate·조건·인용·revises를 그대로 두고 state만 retired로 바꾸는 전환이다. 기존 내용을 고치거나 accepted로 되돌리는 API로 확대하지 않는다.
- 기존 record 자신의 bytes와 expectedRevision, workspace admission, operation identity, source CAS, intent/receipt는 반드시 결속한다. state-only 동일성은 UI 선언이 아니라 writer가 비교한다.
- 이 정확한 state-only 전환에서는 과거 외부 인용·endpoint가 현재도 유효하다는 조건을 요구하지 않는다. 원문이나 endpoint를 새 사실로 승인하는 동작이 아니기 때문이다. 일반 accepted 저장과 편집의 strict 검증은 그대로 둔다.
- 기존 prepare/execute/status와 앱의 제출 기록·미확정 관측을 재사용한다. 프로세스 종료·응답 손실 뒤 같은 operation을 관측하며 자동으로 다른 operation을 만들지 않는다.
- 상세의 기존 더 보기 메뉴에서 개인 accepted 기록에만 철회를 제공한다. 현재 연결 목록을 영향 확인 링크로 재사용하고, 영향 조회가 부분이면 수를 확정값으로 표현하지 않는다. 별도 삭제 관리 화면이나 cascade 삭제는 만들지 않는다.
- 철회된 기록은 읽을 수 있고 계산 전제에서는 제외된다. 저장할 수 없는 새 연결·관련 작성 진입점은 숨긴다. 참조 기록의 파일은 보존한다.

**완료:** concept/text/binary의 retired 수정이 상태를 보존한다. endpoint가 변경/삭제되거나 source가 stale인 관계도 내용 변경 없이 철회된다. 동시 own record 편집은 CAS 실패로 보존되고, 재실행/재시작 관측은 중복 쓰기를 만들지 않는다.

### 26.5 B4·B5 — 종류 수정과 모바일 목록

- 새 개념 작성에서만 nodeKind를 고른다. 기존 개념 수정은 종류를 읽기 전용으로 표시한다. 오래된 편집 초안에 남은 nodeKind 변경도 현재 종류로 정리하여 보이지 않는 저장 실패를 막는다.
- 앱 상세의 직접 관계·계산 결과·관련 주장은 각각 기본 20개만 표시한다. 선택형 SDK 읽기 화면의 직접/계산 관계도 같은 기준을 사용한다. 더 보기 한 동작으로 다음 20개를 펼친다. 사용자에게 페이지 크기·정렬·탐색 깊이 설정을 추가하지 않는다.
- 긴 관계 영역은 lazy container로 표시하고 recordID 기반 identity를 유지한다. 대상·자료함·결과 fingerprint가 바뀌면 표시 범위를 초기화한다.
- 직접 작성·외부 인용·계산 결과 구분과 계산 전제 열기는 유지한다. partial은 빈 관계와 구분한다.

**완료:** 기존 개념 편집에서 저장 불가능한 종류를 선택할 수 없다. 처음 화면은 각 관계 목록 최대 20개이며 더 보기로 같은 순서의 다음 항목을 읽는다. 새 관리 화면·단계·설정은 없다.

### 26.6 선별 검증과 완료 기록

| 계약 | 최소 실행 근거 | 실행하지 않을 것 |
| --- | --- | --- |
| B1 | 두 자료함의 같은 ID 분리·반복 안정·내부 참조 일관성·기존 ZIP identity | 별도 RDF 서버·외부 서비스 테스트 |
| B2 | 일반/무관 지식 2,001개 뒤 관계와 경로·scope/stale 기존 회귀 | 대규모 성능 매트릭스·전체 검색 평가 |
| B3 | concept/text/binary 상태 보존·stale/dangling 철회·own CAS·receipt/recovery | 모든 저장 기능의 중복 재검증 |
| B4·B5 | 코드 경로 대조와 공유 UI/iOS 대상 빌드 | 사소한 카운터 테스트·새 UI 자동화 suite |

기존 통과 기록을 이번 수정의 실행 성공으로 재사용하지 않는다. 결과는 실제 실행한 필터·수·빌드 대상과 미실행 범위를 이곳에 남긴다. 물리 기기·VoiceOver·IME·Dynamic Type·실동기화 미확인 상태는 별도 근거 없이 완료로 바꾸지 않는다.

**이번 보완 결과: B1–B5 구현 반영.**

| 항목 | 실제 변경 |
| --- | --- |
| B1 | `WikiKnowledgeGraphExport.swift`의 workspace UUID formatter가 노드·주장·predicate·근거·계산 결과·manifest 및 내부 참조의 IRI를 함께 분리한다. 정본 recordID·predicateID와 기존 ZIP identity는 유지한다. |
| B2 | `MarkdownParser`·`WikiDocument`의 metadataVersion 2에 작은 후보 index를 보존한다. `knowledgeGraphRead(requiredReferences:)`가 선택 component만 정본 reader로 넘긴다. 명시적 `form/revises: null`도 기존 Optional 의미로 읽는다. profile 없는 개인 기록 조회는 파일 생성 없이 실행한다. |
| B3 | 기존 writer가 accepted 기록과 내용이 같은 retired 전환만 외부 현재성 검사에서 제외한다. execute가 own before hash와 정확한 state-only after bytes를 다시 검사한다. 앱의 세 개인 편집 경로는 현재 state를 보존하고 같은 제출/관측 경로로 철회한다. |
| B4 | 기존 개념 종류는 읽기 전용이다. 편집 초안 복원에서도 현재 종류로 정리한다. |
| B5 | 앱 상세는 node-scoped inventory를 사용하며 직접·계산·관련 주장 목록을 20개씩 펼친다. 선택형 SDK 읽기 화면도 직접·계산 관계를 20개씩 표시한다. 새 설정·관리 화면은 추가하지 않았다. |

2026-12-03, 같은 Xcode/Swift 환경에서 아래만 실행했다. 고유 테스트 함수 **28개가 통과**했고, 그중 대형 자료함 조회 함수는 일반 문서/무관한 지식 노드 두 조건으로 실행했다.

| 실행 | 결과·범위 |
| --- | --- |
| KnowledgeGraphExport / PersonalKnowledgeWorkflow / KnowledgeConcept / KnowledgeAssertionWorkflow | **19개 통과**. 자료함 namespace·내부 참조·상태-only 철회·stale/dangling 보존·own CAS·receipt 재실행·기존 v1/인용 writer 경계. |
| KnowledgeGraphQuery | **7개 통과**, 48.123초. 큰 자료함 두 조건, cold state, nullable Optional, 분류·경로·scope·source-only·목록 cursor·정확 ID·stale 인용·ZIP identity. |
| 개인 수정 상태 보존 / 철회 복구의 UI model 반례 | **2개 통과**. concept/text/binary retired 편집 보존, 이전 제출/receipt 관측으로 새 쓰기 없이 복구. |
| SwiftPM 공유 UI·SDK UI 컴파일 | **성공**. 위 선별 테스트 빌드에서 FolioUI/FolioSDKUI를 컴파일했다. |
| FolioIOS Debug arm64 Simulator 대상 | **BUILD SUCCEEDED**. 앱·공유 writer·화면을 컴파일/링크했다. |

첫 선별 실행에서는 확장한 조회 fixture의 제목 기대값과 60초 제한에 걸린 반복 호출 구성을 수정했다. 목록 재개 테스트를 원래 과업으로 돌리고 cold 관계 조회를 두 입력 조건으로 분리한 뒤 **KnowledgeGraphQueryTests만 재실행**했다. 실패한 첫 전체 필터를 통과로 세거나 무관한 suite를 다시 실행하지 않았다.

실행 기록: `/tmp/folio-ontology-followup-tests.log`, `/tmp/folio-ontology-followup-query-tests.log`, `/tmp/folio-ontology-followup-ios-build.log`. Vendor의 원 출처 해시는 유지하고 adaptation 체크섬만 최종 소스에 맞췄다. 25절의 실기기·접근성·실동기화 미확인 상태는 그대로다. 이번 빌드를 새 실기기 조작이나 성능 실측으로 취급하지 않는다.

## 27. 개인 온톨로지의 에이전트 직접 사용

### 27.1 정체성과 이번 범위

결정일은 2026-12-04, Asia/Seoul이다. Folio는 개인이 자료와 자신의 생각을 개념·대상·주장·관계로 보존하고 다시 사용하는 모바일 온톨로지다. 화면과 에이전트는 같은 지식 기록, predicate 정의, revision, 원문 검증, CAS writer, operation receipt를 사용한다. 에이전트 대화나 MCP가 두 번째 지식 정본이 되지 않는다.

이번 결과는 **사용자가 한 번 자료함을 연결한 뒤, 에이전트가 대상을 찾고 개인 기록·관계의 변경을 준비하고 실행 결과까지 관측할 수 있는 실제 도구 경로**다. 아래 계약을 문서로 먼저 확정한 뒤 구현했다. 실제 수행한 범위와 미확인은 27.8절에 구분한다.

- 기본 외부 연결은 별도 `AgentIntegration` 패키지의 Swift stdio 실행 파일 `FolioMCP`다. HTTP listener·원격 sync·그래프 DB·모델·계정 서비스를 추가하지 않는다.
- root `FolioCore`의 transport 독립 `FolioKnowledgeTools`가 의미 입력, 결과 DTO, 변경 준비와 관측을 소유한다. iOS와 다른 Swift 호스트도 같은 세션 factory로 사용할 수 있다.
- 기존 `FolioAgentsCLI`는 스킬/플러그인 관리 도구다. 이를 지식 도구로 바꾸거나 같은 명령을 복제하지 않는다.
- 선택형 Mac SEMI는 기존 문서·원문 기능의 호환 경로로 보존한다. 이번 새 온톨로지 도구를 별도의 SEMI 구현으로 다시 만들지 않는다. 기본 MCP 연결은 외부 SEMI SDK 경로를 요구하지 않는다.
- 클래스별 임의 속성 엔진·전체 OWL/SHACL·기업 시간선·자동 병합·전체 그래프 캔버스는 추가하지 않는다.

### 27.2 한 번 연결하고 같은 대상을 다루는 흐름

외부 호스트는 실행 경로와 `--workspace /절대/자료함/경로`를 한 번 지정한다. 기본은 읽기 전용이다. `--allow-writes`는 그 자료함의 지식 변경 권한을 명시적으로 부여하는 시작 옵션이며 모델 인수로 변경할 수 없다. 상태 폴더는 호스트별 기본 Application Support 경로를 사용하고, 필요한 호스트만 `--state-directory`를 지정한다. 도구가 자료함을 바꾸거나 임의 경로를 받지 않는다. iOS에 상시 MCP subprocess나 네트워크 서버를 켜지 않는다.

대표 요청은 “내 실험 A를 학습 활동의 사례로 연결해줘”다. 에이전트가 현재 후보·종류·관계 정의를 읽고 ID를 선택한다. 동명 후보나 의미가 모호할 때만 사용자 의도를 확인한다. 변경 준비가 현재 endpoint와 관계 뜻을 결속하고, 호스트가 허용한 실행이 같은 준비 항목을 적용한다. 결과는 operationID·실제 저장된 대상·새 revision·계산 전제와 함께 읽을 수 있어야 한다. 후속 수정과 철회도 같은 대상을 사용한다.

새 채팅 화면, 필드 복사 안내, 별도 승인 대시보드, 매번 반복하는 설정 질문을 추가하지 않는다. 기존 호스트의 승인·위임 정책은 유지한다. MCP 연결이나 tool annotation을 사용자 승인 증거라고 해석하지 않는다.

### 27.3 도구의 입력·출력 계약

고정된 작은 registry를 `tools/list`와 Swift 호스트가 공유한다. inputSchema는 discovery용이며 unknown key·타입·UTF-8 크기·목록 수는 공통 도구 계층에서도 검사한다. UI/모델에 path·scope·provenance·state·schema binding·내부 operation 생성 권한을 주지 않는다.

| 도구 | 입력 | 실제 결과와 한도 |
| --- | --- | --- |
| `folio_find` | query·선택 kind·cursor | stable ID·이름·종류·revision·작성 출처·현재성, 기본 20개와 다음 cursor. 동명/별칭은 ID로 구분하며 자동 병합하지 않는다. |
| `folio_read` | nodeRef, 선택 evidenceID | 기록·현재 revision·관계 정의·원문 상태. evidenceID가 있으면 그 기록에 속한 근거만 기존 strict reader로 열어 인용을 반환한다. 저장된 인용 metadata를 검증된 quotation으로 노출하지 않는다. |
| `folio_query` | nodeRef, 선택 toRef | 직접 관계와 제한 계산/전제. toRef가 있으면 bounded path. 자료함 밖으로 scope를 넓히지 않으며 결과 수·전개 한도와 partial을 보존한다. |
| `folio_prepare` | action과 의미 정보, 수정/철회의 nodeRef·expectedRevision | 새 ID와 operationID, exact preview, profile/endpoint bindings, planID. 원문은 바꾸지 않는다. |
| `folio_execute` | planID | 저장 receipt 또는 관측 상태. 임의 JSON patch·변경된 plan·새 operation을 입력받지 않는다. 읽기 전용 연결에서는 거부한다. |
| `folio_operation` | 선택 planID | 해당 operation의 committed/applied/uncertain/notObserved/재준비 필요와 남은 효과. ID를 잃은 경우 현재 recovery scope의 제한된 준비 목록을 반환한다. 쓰기를 재실행하지 않는다. |
| `folio_discard` | planID | 실행 전 준비 또는 쓰기 미관측이 확인된 준비만 해제한다. 실행 중·uncertain은 보존하며, 이미 발생한 원문 효과를 undo했다고 표시하지 않는다. |

조회 DTO는 원문 저장 형식을 복제하지 않고 도구에 필요한 필드만 제공한다. 직접 관계·계산 결과·원문·개인 작성은 서로 다른 값으로 표시한다. 큰 기록은 항목 단위로 제한하고 누락/partial을 명시하며 JSON 중간을 잘라 유효하지 않은 응답을 만들지 않는다.

### 27.4 개인 작성과 의미 권한

`folio_prepare`의 action은 concept, thought, relation, retire로 제한한다.

- concept: 이름, 선택 정의·별칭·분야·nodeKind. 새 작성의 기본은 concept다. 기존 종류 변경은 거부하며 생략한 선택 입력은 기존 값을 보존한다.
- thought: 문장과 선택 conceptIDs. 개인 문장은 unquoted로 저장한다. 기존 source-backed assertion을 개인 문장으로 덮어쓰지 않는다.
- relation: subjectRef·objectRef와 기존 predicateID. 새 사용자 관계가 명시적으로 필요하면 이름·정의만 받아 endpoint의 현재 종류에 맞춘 directOnly predicate를 만든다. 기존 predicate의 뜻을 바꾸지 않는다. 조건은 선택 입력이다.
- retire: nodeRef와 expectedRevision. 내용은 보존하고 기존 state-only 철회 API를 사용한다.
- 수정과 철회는 읽은 expectedRevision을 요구한다. endpoint·schema·predicate 의미는 준비 때 현재 상태로 결속하고 실행 직전에 기존 writer가 다시 검사한다. 사용 중인 수동 초안과 충돌하면 보존하고 명확한 오류를 반환한다.
- 신규 에이전트 작성은 host가 `modelProposal` origin, connector producer ID, 실제 정규 입력 digest를 결속한다. 모델이 `userAuthored`를 선택할 수 없다. 확인하지 못한 모델 이름은 만들지 않는다.
- 기존 기록 수정은 최초 provenance를 유지한다. 모델 출처 기록도 앱에서 같은 개인 기록의 범위 안에서 수정·철회할 수 있어야 한다. 표시 문구는 “모델 제안에서 시작”처럼 실제로 확인한 출처만 말하며, 자동 실행을 수동 사용자 검토라고 표현하지 않는다.
- source-backed v1의 strict decoder, 원문 검증, 기존 추출 provider와 source-only 검색은 그대로 둔다. `decodeInput`의 v1 제한을 느슨하게 만들어 v2를 통과시키지 않는다.

### 27.5 준비·실행·복구의 한 소유자

준비한 도구 변경은 기존 `FolioSession`의 recovery scope 아래 작은 checkpoint로 보존한다. 이는 새 source writer나 background queue가 아니다. worker, 자동 재시도, 다른 자료함 재바인딩을 만들지 않는다. session lock·계정·root·workspace identity의 기존 경계를 재사용하고, 세션 전환 뒤 이전 도구 객체의 늦은 결과는 거부한다.

각 checkpoint는 version, scope, planID/primary operationID, 예정 recordID, 의미 입력 digest, profile operationID, 정확한 준비 edit, 제출 단계만 보존한다. 파일은 bounded JSON·일반 파일·no-follow·원자적 교체로 관리한다. tool 인수는 checkpoint bytes나 보관 경로를 조작할 수 없다.

1. 준비는 의미 입력을 검사하고 IDs와 현재 대상·revision을 결속한다. 필요한 기본/새 predicate profile과 관계를 한 preview에 보여준다. `_ontology.md`가 없어도 준비에서 만들지 않는다.
2. 실행은 checkpoint를 먼저 제출 상태로 보존한다. profile이 필요하면 같은 writer로 먼저 저장하고 그 operation의 결과를 관측한다. 관계 저장은 별도 commit이며 원자적 bundle로 약속하지 않는다.
3. profile commit 뒤 관계를 준비하고 exact edit를 checkpoint한 후 같은 primary operation을 실행한다. profile/primary ID와 예정 recordID를 중간에 새로 만들지 않는다.
4. 응답 손실·취소·종료 뒤에는 같은 operation을 먼저 관측한다. committed는 과거 receipt를 우선한다. source bytes만 관측된 경우 applied와 receipt 미확인을 구분한다. uncertain은 재실행하지 않는다.
5. domain prepare 직후 checkpoint 전 종료로 exact edit를 복원할 수 없으면 source 쓰기 미관측과 own revision을 확인한 뒤 재준비 필요를 반환한다. 다음 명시 준비는 기존 예정 recordID를 보존한다. uncertain에서 자동으로 다른 operation을 만들지 않는다.
6. 완료된 primary receipt가 확인되면 중복 plan snapshot은 정리할 수 있다. 실제 완료 이력의 권한자는 기존 writer receipt다. 원문과 관계 파일을 정리 대상으로 삼지 않는다.

`FolioSession.prepareKnowledgeRetirement` façade를 추가해 하위 workspace를 우회하지 않아도 같은 경로로 철회할 수 있게 한다. 도구는 성공 토스트나 정상 응답 수신만으로 완료를 선언하지 않고 실제 receipt/읽기 결과로 말한다.

### 27.6 MCP transport와 호환 범위

`AgentIntegration`은 root FolioCore와 사용자가 만든 [axiom-orient/swiftMcp](https://github.com/axiom-orient/swiftMcp)의 **0.4.4**를 직접 참조한다. 로컬 clean checkout의 해당 tag와 HEAD는 `87e5fb83b9fba0576c68d9d7c1dbd848390bfcf7`로 같으며, GitHub의 같은 tag Package.swift도 확인했다. `MCP`·`MCPStdioServer` 제품만 사용하고 HTTP·Tasks·conformance 실행 파일을 가져오지 않는다. 이 SDK의 manifest에는 외부 의존성이 없다. root/iOS manifest에 MCP 의존성을 추가하지 않으며 별도 lockfile로 해결 revision을 고정한다. 직접 JSON-RPC parser·stdio framing·취소 런타임을 재작성하지 않는다.

- 공개 프로필은 사용자 SDK가 구현한 **2026-07-28 stdio**다. `server/discover`와 요청별 `_meta`를 사용하며, 지원하지 않는 initialize 기반 클라이언트의 호환성을 광고하거나 별도 옛 프로토콜 shim을 만들지 않는다.
- `MCPServerBuilder`의 tool resolver와 표준 list/call 등록, `MCPStdioServerRunner`를 사용한다. tools만 광고하며 resources/prompts/sampling/tasks/HTTP는 제공하지 않는다. SDK의 JSON schema 검증과 공통 도구의 의미·권한·크기 검증을 함께 유지한다.
- SDK 어댑터는 도구 목록·JSON 값 변환·공통 call·오류 매핑만 맡는다. 도메인 writer나 입력 decoder를 복제하지 않는다.
- stdout은 프로토콜 전용이다. 진단은 stderr이며 CLI help는 서버 시작 전만 출력한다. 메시지는 SDK의 UTF-8 개행 framing을 사용한다.
- cancellation은 같은 실행 요청을 취소할 뿐 commit을 rollback하지 않는다. CancellationError를 일반 오류로 삼키지 않는다. 종료 이후 operation 관측이 가능하도록 checkpoint를 먼저 보존한다.
- 새 모델·유료 호출·네트워크 데이터 전송·외부 클라이언트 설정 자동 수정을 하지 않는다.

구현 근거: [사용자 SDK 0.4.4](https://github.com/axiom-orient/swiftMcp/tree/0.4.4), [2026 stdio](https://modelcontextprotocol.io/specification/2026-07-28/basic/transports/stdio), [tools](https://modelcontextprotocol.io/specification/2026-07-28/server/tools), [versioning](https://modelcontextprotocol.io/specification/2026-07-28/basic/versioning). 의존성 해결과 실제 링크 target은 구분해서 기록한다.

### 27.7 작성 분담·완료 기준·선별 검증

| 순서 | 변경 단위 | 완료 조건 |
| --- | --- | --- |
| A1 | SDK retirement façade·scoped checkpoint hooks | 기존 admission/lock 유지, 재시작 후 같은 scope에서만 준비를 읽음, 일반 저장 경로 재사용 |
| A2 | 공통 도구 registry·DTO·v2 의미 입력·계획 실행 | 출처 위장/unknown fields 거부, private 작성·연결·수정·철회·관측을 같은 object로 수행 |
| A3 | 앱에서 모델 기록 수정·철회와 중립 출처 문구 | 기존 개인 폼 재사용, 최초 모델 provenance 보존, 새 화면/설정 없음 |
| A4 | 별도 stdio executable와 사용자 swiftMcp bridge | 기본 SEMI 없이 discovery/조회/변경/관측 경로 연결, root/iOS 의존성 불변 |
| A5 | 문서·패키지 사용법·필수 실행 근거 정합 | 실제 가능한 command/config 한 가지 예시, Current/Target 및 미실행 한계 명시 |

각 파일의 작성자는 한 명으로 고정한다. 원문·scope·provenance·CAS·receipt·초기 profile+관계의 중간 실패를 잡는 핵심 회귀만 작성한다. MCP는 fixture 자료함에서 server/discover→tools/list→개념 생성/관계→읽기/관측을 실제 stdio로 한 번 확인한다. 모델 호출·전체 회귀·호스트/기기 매트릭스·새 UI 자동화는 반복하지 않는다. 공유 화면을 바꾸므로 필요한 iOS 대상 빌드는 수행한다. 실제 Codex/Claude UI 설정·iPhone 원격 연결·지원 범위 밖 MCP 프로필은 별도 관찰 없이 완료라고 쓰지 않는다.

### 27.8 구현 결과와 실제 실행 근거

**A1–A5 구현 반영.** 자료함·세션 연결, 명시적 호스트 권한, 공통 도구, 모델 출처를 보존하는 앱 수정, 사용자 SDK stdio 어댑터를 연결했다.

- `FolioSession.knowledgeTools`와 retirement façade가 기존 admission·scope·writer를 사용한다. `ToolPlans`는 같은 recovery lock 아래에서만 읽고 쓰며 source ledger와 별도 worker를 만들지 않는다.
- `FolioKnowledgeTools`·`FolioKnowledgeToolPlan`·`FolioKnowledgeToolSchema`가 고정 7개 도구의 discovery·의미 입력·preview·실행·관측을 담당한다. 새 host 필드를 모델 JSON으로 받지 않으며 기존 v1 decoder는 유지했다.
- profile 저장 전 중단과 profile commit 후 primary 준비 중단을 구분했다. 쓰기 미관측을 확인한 재준비만 같은 예정 recordID를 유지하고, applied/uncertain은 관측만 한다.
- private modelProposal 기록을 앱의 기존 개인 폼으로 수정·철회하며 최초 provenance와 state를 보존한다. 새 모델 출처 문구는 중립화하고 과거 Concept 본문은 두 canonical 표현만 정확히 읽어 보존한다. 기존 파일을 일괄 재작성하지 않는다.
- `AgentIntegration`은 사용자 `swiftMcp 0.4.4`의 MCP/MCPStdioServer만 연결한다. 해당 SDK 저장소와 root Package.swift/Package.resolved를 수정하지 않았다. SDK 자체의 외부 의존성은 없고, AgentIntegration에서 해결한 나머지는 root가 이미 쓰는 markdown/cmark·Yams·ZIPFoundation이다.
- 현재 제품 정체성은 README에서, 도구 인수·연결 예시는 [SDK의 에이전트 연결 절](SWIFTPM_SDK.md#에이전트-도구와-mcp)에서 관리한다. 별도 에이전트 사용 문서를 복제하지 않았다.

2026-12-04 Xcode 환경에서 **고유 핵심 회귀 20개가 통과**했다.

| 실행 | 실제 결과 |
| --- | --- |
| 도구 의미·복구 3개 | 권한/unknown 필드/모델 출처/준비 무효과/receipt-first, profile 두 중간 경계·재시작·동일 ID 재준비, 외부 source 편집·미저장 수동 초안 보존 통과 |
| checkpoint 저장 3개 | 재시작·scope·손상·symlink·용량·목록 한도·접근 철회·닫힌 세션 락 해제 통과 |
| 앱 모델 기록 수정 1개 | Concept/text/binary의 수정→철회→retired 수정, provenance/state 보존과 좁은 옛 본문 읽기 통과 |
| 기존 Concept/Assertion writer 11개 | v1 인용·unknown metadata·원문/개념 binding·CAS·기존 operation 복구 회귀 통과 |
| MCP 옵션/실제 stdio 2개 | 기본 readOnly의 쓰기 도구 미노출, allow-writes에서 실제 개념 3개·관계 2개 저장, 두 전제 분류 계산, 종료/readonly 재시작 뒤 같은 ID·모델 출처·committed receipt·경로 조회 통과 |
| 빌드 | FolioCore, 공유 FolioUI/FolioSDKUI, 최종 FolioMCP 제품과 FolioIOS Debug arm64 Simulator 대상 성공 |

첫 회귀의 외부 편집 fixture에서 원문 목록 갱신을 생략한 부분을 바로잡았다. 코드 검토에서 찾은 profile 미관측 재준비 분기도 수정한 뒤, 해당 도구 회귀 3개만 다시 실행했다. 통과한 다른 suite를 반복하지 않았다. 테스트 실행은 명령별 full Xcode toolchain을 사용했으며 전역 Xcode 설정은 바꾸지 않았다.

기록은 `/tmp/folio-agent-tests.log`(기존 writer·앱·store), `/tmp/folio-agent-tools-tests.log`(최종 도구 3개), `/tmp/folio-mcp-tests.log`(실제 subprocess 2개), `/tmp/folio-mcp-final-build.log`, `/tmp/folio-agent-ios-build.log`다. 임시 자료함과 임시 상태만 사용했다. 개인 자료함, 외부 클라이언트 설정, 사용자 SwiftMcp 저장소를 변경하지 않았다.

실제 Codex/Claude UI 연결·자연어에 따른 모델의 도구 선택·iPhone/iPad 실기기·iCloud 다중 기기·접근성은 이번에 **NOT_RUN**이다. 2026-07-28 프로필의 사용자 SDK client/server stdio 관찰을 다른 프로토콜이나 외부 호스트의 호환 성공으로 확대하지 않는다. 코드·선별 회귀 완료와 외부 배포 완료를 구분한다.

## 28. 공통 제품 명령·Mac CLI·플랫폼별 MCP

### 28.1 목표와 범위

2026-12-04, 이전 검토의 세 인터페이스 결함과 기능 노출 공백을 이번 작업 범위로 확정한다. Folio의 정체성은 개인 모바일 온톨로지다. Mac CLI와 MCP가 서로 다른 제품 로직을 갖지 않으며 같은 명령·권한·원문·저장 결과를 사용한다. 이 절은 구현 전에 작성한 Target이며 완료 근거는 마지막에 기록한다.

- **Mac CLI:** 사람이 직접 실행하거나 자동화가 호출할 수 있는 일반 제품 명령이다. MCP 서버 실행 파일과 역할을 구분한다.
- **Mac MCP:** 같은 명령 catalogue와 결과를 사용자 `swiftMcp 0.4.4` stdio로 제공한다.
- **iOS:** CLI·subprocess를 넣지 않는다. 같은 공통 명령과 사용자 SDK의 MCP bridge를 앱 수명 안에서 사용한다. 외부 에이전트 접속인지 앱 안 호출인지에 따른 노출·인증 결정은 사용자 확인 항목이다. 이 결정 전에는 LAN listener나 계정 연결을 자동 시작하지 않는다.
- **제품 기능 전체:** 자료함·문서·파일·원문 검색/인용·개인 지식·관계/분류·구조 검증·비교·PDF/OCR·가져오기/내보내기·작업 관측을 뜻한다. 화면 배치·스크롤·OS 권한 팝업은 domain command가 아니다. 빌드·서명·배포·플러그인 설치는 기존 별도 개발/관리 권한 영역으로 유지한다.

### 28.2 실제 기능과 명령의 대응

고정 catalogue 한 곳에서 CLI help/schema와 MCP tools/list를 만든다. 기존 7개 도구의 의미는 유지하며 한 도구에 무관한 shell 동작을 넣지 않는다. CLI가 MCP 서버에서 shell을 실행하거나 MCP가 CLI subprocess를 실행해 원문을 쓰지 않는다.

| 제품 과업 | 공통 명령 | 실제 owner·제약 |
| --- | --- | --- |
| 자료함 상태·연결 | workspace status | 선택한 root의 실제 ID·진단·범위. 연결 전 host가 root를 선택한다. |
| 새 자료함·ZIP 복원 | workspace create/import | host가 지정한 정확 destination만 사용한다. 기존 자료함에 merge/덮어쓰기하지 않는다. 기존 identity/ZIP 검증을 사용한다. |
| 문서·폴더·휴지통 목록 | documents/library/trash | stable ID·relative path·tree/source revision·cursor. 임의 filesystem 열람 없음. |
| 일반 문서 읽기 | document read | 자료함 내부의 ID·현재 revision과 원문. derived note는 원문 evidence로 승격하지 않는다. |
| 문서 작성·편집·메타데이터 | source prepare→execute | 기존 raw/metadata writer. ID 보존, expectedRevision, 수동 초안 충돌, 알 수 없는 필드 보존. |
| 폴더 생성·이동·휴지통·복원·영구삭제 | file prepare→execute | 기존 WikiFileOperation/journal/receipt. 이동의 backlink 보존은 기존 owner가 담당한다. |
| Markdown/PDF 등 가져오기 | import prepare→execute | host file grant를 기존 Markdown/attachment import에 전달한다. 복사와 note 저장의 부분 효과를 구분한다. |
| 원문 검색·통합 조회 | search | 기존 lexical 기본·선택 scope·source-only/저장 주장 구분. 구성된 provider만 사용한다. |
| 개념·주장·분류·관계 | 기존 find/read/query/prepare/execute | 기존 v2 개인 명령과 별도의 v1 source-backed 입력을 같은 writer에 연결한다. |
| 주장 비교 | compare | 기존 current-source 비교. 문구/단위 차이를 논리적 모순·진실로 확대하지 않는다. |
| PDF 근거·구조·미리보기 | evidence/PDF | 기존 strict evidence reader와 구조 recognizer. 저장 인용을 검증 없이 내보내지 않는다. |
| OCR 인용 이관 | OCR review→prepare→execute/status | 기존 origin/review/migration owner. 모델 JSON이 review 객체를 위조하지 못한다. 호스트가 앱과 같은 OCR provider를 고정 주입한다. |
| graph 구조 검사 | graph validate | 기존 제한 규칙·문제·partial 보고, source 쓰기 없음. |
| Markdown·ZIP·JSON-LD 내보내기 | export | 기존 exporter가 만든 exact bytes/private artifact. 로컬 DB·초안·계정 비밀을 source ZIP에 넣지 않는다. |
| 취소 후/재시작 관측 | operation/discard | 종류별 기존 receipt/intent의 read-only 관측. 상태 조회에 effect 함수를 호출하지 않는다. |

생성/embedding 모델 선택 UI나 새로운 유료 호출을 추가하지 않는다. 선택형 모델 확장점은 등록된 호스트 구성에서만 제공하고 미구성 기능을 성공으로 가장하지 않는다. 새로운 command가 기존 인용 검증과 v1 strict decoder를 완화하지 않아야 한다.

### 28.3 입력·출력·CLI 계약

1. 모든 응답에 공통 schemaVersion·command·ok·status를 둔다. errors는 code/message, 효과가 있거나 불확실하면 operation/plan과 관측 경로를 포함한다. 기존 필드는 유지하되 새 metadata를 추가한다.
2. 정상 읽기·prepared·committed·partial·notObserved·applied·uncertain·needsPreparation·discarded를 구분한다. `isError`와 domain status를 혼동하지 않는다. 불확실한 효과를 성공/실패 중 하나로 축약하지 않는다.
3. 각 descriptor에 outputSchema를 제공한다. 정상/오류 envelope와 도구별 주요 필드를 같은 catalogue에서 검증할 수 있게 한다. CLI JSON과 MCP structuredContent는 같은 payload다.
4. definition의 빈 문자열은 명시적 제거다. schema와 runtime이 같은 규칙을 사용한다. node가 있으면 expectedRevision이 필요하고 없으면 금지한다. relation은 기존 predicateID와 새 predicate 정의 중 정확히 하나만 받는다.
5. 명시한 UTF-8 bytes·항목 수·허용 key 검사를 유지한다. 결과 본문은 1 MiB 안에서 반환하여 structuredContent와 text를 함께 실어도 4 MiB 전송 한도에 맞춘다. outputSchema는 기존 도메인 검사의 대체물이 아니다.
6. Mac CLI는 `FolioCLI <명령> --workspace ABS [--input FILE|-]`와 schema/help discovery를 제공한다. JSON stdin/file은 긴 한국어·Markdown을 shell escaping 없이 전달한다. stdout은 결과 JSON만, stderr는 진단만 쓴다.
7. CLI 종료 코드는 정상/완료 0, 입력 오류 2, 충돌/재준비 필요 3, 접근/실행 불가 4, applied/uncertain 5로 고정한다. partial 읽기는 JSON의 complete/cursor로 알리며 정상 읽기 자체를 실패로 표시하지 않는다.
8. CLI와 MCP는 같은 record를 다루지만 host recovery namespace는 구분한다. 장시간 열린 MCP 세션과 일회 CLI가 같은 복구 lock을 빼앗지 않는다. plan/receipt는 원래 host scope의 작업이며 다른 host에서 같은 UUID를 자동 이어붙이지 않는다. 응답은 현재 host/workspace 범위를 표시한다.
9. CLI 작성은 모델 제안으로 위장하지 않는다. host가 automation origin·connector ID·입력 digest를 결속한다. MCP agent 작성의 modelProposal과 기존 userAuthored는 유지한다. 모델 JSON에는 이 분류를 바꿀 권한이 없다.

### 28.4 조회 페이징과 관계 사전검증

- `folio_query`는 직접 관계/계산 결과에 기본 20개와 nextCursor를 반환한다. 같은 요청을 반복하는 prefix 문제가 없어야 한다. cursor는 node·요청·graph fingerprint·profile/source scope에 결속한다. 변경되면 expired cursor를 반환하고 새 범위로 다시 읽는다.
- coverageComplete는 원래 graph 검사 범위, complete는 이번 조회의 끝까지 반환 여부를 구분한다. 경로의 폭발을 막는 기존 최대 depth·전개·증명 경로 수는 유지한다.
- profile 생성/추가가 필요한 관계도 `prepared` 반환 전에 현재 endpoint·종류·상태·후보 predicate 의미·관련 성분의 순환/충돌을 검사한다. 후보 profile을 적용해 다시 활성화될 기존 관계도 검사한다.
- 새 사전검증 API는 WikiWorkspace가 소유한다. 기존 raw/evidence/endpoint 검사를 공유하며 후보 의미만 private overload로 대체한다. 실제 prepare/execute는 설치된 현재 profile과 revision을 다시 검사한다.
- 검증 실패 때 `_ontology.md`·원문·operation effect를 만들지 않는다. 사전검증을 통과해도 이후 변경으로 실패할 수 있으므로 source CAS와 마지막 gate는 유지한다.

### 28.5 SDK 경계·file grant·복구

FolioSession에 scoped read/write gateway와 필요한 façade를 추가한다. private workspace를 외부에 노출하지 않는다. 원문을 commit한 뒤 projection 갱신이 실패했다고 commit을 실패로 바꾸지 않는다.

- source/raw/metadata/Markdown import는 기존 WikiPreparedEdit와 ToolPlans checkpoint를 사용한다.
- file 작업은 Codable operation·operationID·expected tree revision을 보존하고 기존 performFileOperation을 사용한다. exact backlink patch가 준비에서 고정됐다고 약속하지 않는다. read-only file status API는 기존 journal.existing()만 읽는다.
- attachment import는 기존 imported/intent 관측, attachment copy, note 저장, finish의 원래 순서를 보존한다. 부분 효과를 숨기거나 다른 operation으로 자동 재복사하지 않는다.
- 외부 입력 파일은 host가 선택한 file grant ID로만 전달한다. CLI의 --file은 이 host grant를 만든다. MCP 인수가 임의 로컬 절대 경로를 읽는 권한으로 바뀌지 않는다. iOS 파일 선택도 같은 grant 경계를 사용한다.
- PDF/OCR review·evidence·export artifact는 opaque handle로 유지한다. handle은 같은 source/recovery scope와 현재 revision에 결속되며 모델이 저장 객체를 재구성하지 않는다.
- 내보내기 artifact는 private resource이며 CLI host의 --output이 지정 파일로 복사한다. MCP도 동일 artifact의 metadata/read를 제공한다. source 밖 목적지를 도구가 임의로 선택하지 않는다.
- workspace create/ZIP restore에는 기존 receipt가 없으므로 고정 destination의 결과·ID를 관측한다. 부분 폴더를 삭제·덮어쓰기하거나 응답 손실 후 다른 자료함을 자동 생성하지 않는다.
- 공통 host의 workspace bootstrap은 로컬 목적지만 허용한다. iCloud host와 ubiquitous 부모 경로는 source 효과·intent 저장 전에 거부한다. 기존 iCloud 자료함 연결·편집은 실제 계정 admission을 사용하고, 새 iCloud 자료함은 기존 앱의 managed-create 흐름을 유지한다.

### 28.6 iOS/Mac MCP 연결과 수명

MCP bridge는 executable에서 분리한 공통 library로 만든다. Mac stdio와 iOS/Mac host가 같은 registry·outputSchema·권한 필터를 사용한다. root FolioCore/FolioUI에 transport 패키지 의존성을 역으로 넣어 cycle을 만들지 않는다. 앱 composition target이 library를 연결한다.

앱 안 에이전트는 FolioSession 또는 공통 명령 서비스를 직접 호출한다. MCP는 외부 앱과 Mac에서 현재 iOS/Mac 자료함을 호출할 때만 필요하다. 같은 프로세스의 in-memory MCP를 외부 연결 구현으로 간주하지 않는다.

사용자 SDK HTTPServer의 publicEndpoint는 실제 TLS listener가 아니다. 외부 연결에는 Network.framework의 TLS 1.2 PSK와 ALPN `folio-mcp/1`을 사용하는 전용 binding 하나를 구현한다. Apple은 PSK가 TLS 1.3·QUIC에 적용되지 않는다고 명시한다([TN3213](https://developer.apple.com/documentation/technotes/tn3213-moving-from-multipeer-connectivity-to-network-framework)). 기존 nearby 파일 전송의 비밀키·도메인은 재사용하지 않는다.

- 호스트에서 생성한 32-byte 무작위 비밀키와 불투명 service ID를 native 공유 기능으로 전달한다. 연결 파일은 비밀번호와 같은 private 자료다. 읽기 전용이 기본이며 쓰기 허용은 서버 화면이 결정한다. 클라이언트 파일 수정으로 권한·작성 기원을 바꾸지 못한다.
- 연결은 사용자가 켠 현재 앱 수명에 한정한다. disable·쓰기 권한 변경·자료함/계정 변경 때 키를 교체하거나 폐기하고 앱 재시작 때 자동으로 켜지 않는다. 인증키와 `com.folio.peer` 복구 namespace는 분리해 키 교체가 기존 plan/receipt 삭제로 이어지지 않게 한다.
- Bonjour `_folio-mcp._tcp`로 선택한 service ID를 찾는다. 화면에는 주소·인증서·포트·프로토콜 선택을 넣지 않는다. 로컬 네트워크 설명과 Bonjour service를 두 플랫폼에 선언하고 Mac sandbox에는 server/client 네트워크 권한을 부여한다.
- framing은 UTF-8 JSON-RPC 한 줄당 한 message다. `_meta`·ID·오류·취소는 사용자 SDK의 MCP 2026-07-28 계약을 유지한다. custom binding은 [MCP transport 규격](https://modelcontextprotocol.io/specification/2026-07-28/basic/transports)에 허용된다. HTTP endpoint나 구버전 initialize 호환을 제공한다고 표시하지 않는다.
- 서버는 SDK runner에 bounded byte stream을 전달한다. 공개 RemoteTransport는 iOS에서 Process 없이 요청·응답·취소를 연결한다. Mac `FolioMCP --connect 연결파일.json`은 이 stream을 stdio로 중계해 같은 MCP 명령을 제공한다. Mac 제품 CLI에는 별도 원격 모드를 중복 구현하지 않는다.
- 첨부 입력은 `folio_input`의 bounded chunk upload로 private fileID를 만든 뒤 기존 import prepare/execute를 사용한다. host 선택 파일과 업로드 bytes의 기원을 구분하고, 업로드 Markdown이 온톨로지 기록을 위조하지 못하도록 raw-create와 같은 제약을 적용한다. 클라이언트 앱이 chunk 반복을 처리하며 사용자에게 단계로 노출하지 않는다.

iOS는 foreground·보호 데이터·현재 자료함 admission 안에서만 명령을 허용한다. background·잠금·계정/자료함 전환에는 gate를 동기적으로 revoke하고 연결과 진행 작업을 drain한 뒤 원문 접근권을 해제한다. checkpoint는 보존하되 재개 후 이전 effect를 자동 replay하지 않는다. [Apple의 background 수명](https://developer.apple.com/documentation/uikit/preparing-your-ui-to-run-in-the-background)에 따라 같은 iPhone에서 앱을 전환하면 Folio가 중단될 수 있다. 따라서 앱 간 상시 서비스를 약속하지 않는다. foreground의 Folio를 Mac/다른 기기에서 호출하는 경로와 앱 내부 직접 호출을 구분한다.

### 28.7 순서·파일 소유와 완료 기준

| 순서 | 작업 | 완료 근거 |
| --- | --- | --- |
| C1 | 입력/출력 contract·query cursor·candidate profile preflight | 빈 정의 제거, 조건부 인수, 21번째 관계 조회, 잘못된 초기 관계의 source 무변경 |
| C2 | SDK façade·공통 제품 명령·file grant/artifact/receipt | 문서 작성/편집·파일 이동/휴지통/복원·import/export·source-backed/비교/PDF/OCR·검증의 실제 연결 |
| C3 | Mac 제품 CLI | 같은 명령 discovery·JSON·종료 코드·읽기/쓰기 권한·준비/관측. iOS에 executable을 넣지 않음 |
| C4 | 플랫폼 MCP library와 앱 composition | 같은 catalogue·TLS-PSK·현재 source gate·종료 정책. 내부 직접 호출과 외부 연결을 분리 |
| C5 | 문서·필수 확인 | CLI/MCP 같은 command contract·실제 subprocess/선택 transport, Mac/iOS 대상 빌드와 제한된 핵심 회귀 |

한 파일의 작성자는 한 명으로 한다. 사용자의 자료함·호스트 MCP 설정·SDK 원본 저장소는 변경하지 않는다. 새 테스트는 기능별 정상/오류/복구 경계에 필요한 것만 작성하고, 동일한 전체 suite를 반복하지 않는다. 구현 완료와 실기기·외부 클라이언트·네트워크 실측을 구분한다.

### 28.8 구현 결과와 최종 확인

**C1–C5 구현 반영.** 앱 내부 SDK 직접 호출, Mac 제품 CLI, 외부 앱과 Mac→iOS/Mac MCP 연결을 같은 명령·원문 소유권에 연결했다. 초기 7개 지식 도구는 공통 제품 catalogue로 확장했으며 별도 제품 명령 정본이나 재시도 worker를 만들지 않았다.

| 책임 | 구현 위치·동작 |
| --- | --- |
| 공통 계약 | `FolioCommandContract`·`FolioKnowledgeToolSchema`·`FolioProductToolSchema`·`FolioAnalysisToolSchema`: action별 필수/배타 필드, schemaVersion·status·scope·input/output schema·종료 코드 |
| SDK 명령 | `FolioCommandHost`·`FolioSession+Commands`·`FolioKnowledgeTools+Products/+Analysis`: 고정 source/location/admission, 기존 문서·file journal·검색·비교·PDF·OCR·export 소유자 재사용 |
| 개인 관계·복구 | `FolioKnowledgeToolPlan`·`WikiKnowledgeGraphWrites`: 후보 profile을 설치하기 전 관련 관계의 의미·순환 검사, 현재 CAS 재검사, 같은 plan/receipt 관측 |
| private 리소스 | `FolioCommandResources`: file grant·upload·evidence·OCR review·artifact를 source/recovery scope 안에서 보존. 업로드 SHA256/크기·중복 offset, symlink·용량 경계 유지 |
| Mac 어댑터 | `AgentIntegration`의 `FolioCLI`·`FolioMCP`·`FolioAgentHost`: JSON·선택 파일·새 export 목적지, 고정 OCR/E5/MiniLM, CLI automation 출처, stdio MCP와 원격 stdio 중계 |
| 외부 연결 | `FolioMCPBridge`·`FolioMCPConnection`: 사용자 SDK 0.4.4, TLS/PSK/ALPN·Bonjour·JSONL·metadata·취소·drain. 16 KiB 단위 소비자 수요 읽기로 큰 frame과 진행 알림의 누락을 막음 |
| 앱 composition | `FolioMCPAppUI`·`FolioAppCommandSource`·`FolioWorkspaceSession`: 기존 메뉴의 앱 연결, 읽기 기본·쓰기 허용·native 공유, source gate 동기 철회→명령 drain→원문 접근 해제 |

2026-12-04, 임시 자료함과 별도 상태 폴더에서 필요한 경계만 확인했다. 기존 writer 전체·모든 UI/OCR suite를 반복하지 않았다.

| 확인 | 결과 |
| --- | --- |
| 도구 의미·복구 6개 | 빈 정의 제거, 초기 상위 개념 순환 거부와 profile/source 무변경, 필수/배타 입력, 21번째 관계 페이지·변경된 cursor, source handle 재시작/원문 변경 거부, 기존 두 commit 복구와 초안 보존 통과 |
| domain 사전검증 2개 | invalid 초기 관계, 후보 profile이 다시 활성화하는 기존 관계의 순환을 검사. 두 profile 상태 parameter 포함 통과 |
| 앱 경계 2개 | modelProposal/automation 기록 편집·철회 시 최초 출처 보존, source close 전에 command lease 철회·drain 통과 |
| 제품 명령 4개 | 문서·metadata·파일 journal/관측·휴지통/복원, grant/import/artifact 재시작·ZIP identity, 업로드 경계·기록 위조 차단, strict v1 인용 작성 통과 |
| CLI/MCP 3개 | 실제 CLI 생성·작성·import/export·종료 코드·권한·동일 catalogue, stdio 재시작 관측, 실제 `FolioMCP --connect`의 TLS→stdio→SDK discover/find 통과 |
| TLS 4개 | 실제 loopback SDK 왕복·metadata·64개 느린 진행 알림·256 KiB/약 4 MiB frame·취소 후 재호출·종료 drain·잘못된 PSK/ALPN·frame 경계 통과 |
| 최종 빌드 | iOS arm64 Simulator 앱(임시 서명), Mac arm64 앱(서명 생략), AgentIntegration 전체 library·CLI·MCP 제품 성공 |

고유 테스트 함수 21개의 결과이며 parameter 실행을 별도 기능 수로 부풀리지 않았다. 검사 중 새 `folio_pdf` schema의 최상위 object type 누락을 고쳤다. 임의 directOnly 자기 관계를 오류로 가정한 fixture는 실제 금지 규칙인 상위 개념 순환으로 바로잡고 그 한 테스트만 다시 실행했다. 초기 128 KiB push buffer에서 정상 큰 frame이 끊길 수 있는 문제는 소비자 수요 기반 읽기로 수정한 뒤 관련 TLS 네 테스트만 다시 확인했다.

로그: `/tmp/folio-final-command-tests.log`와 정정 후 `/tmp/folio-final-input-tests.log`, `/tmp/folio-products-tests.log`, `/tmp/folio-agent-products-tests.log`, `/tmp/folio-mcp-connection-tests.log`, `/tmp/folio-final-agent-build.log`, `/tmp/folio-final-ios-build.log`, `/tmp/folio-final-mac-build.log`. Mac의 기존 iCloud/확장 entitlement는 개발 인증서가 필요하므로 로컬 확인에서는 서명을 생략했다. 프로젝트의 정식 서명·capability 설정을 변경하지 않았다.

이번 확인은 실제 iPhone/iPad·iCloud 다중 기기/계정 전환·일반 외부 AI 호스트의 구버전 프로토콜·스토어 배포·VoiceOver 사용성 인증을 포함하지 않는다. 같은 iPhone의 앱 전환 중 상시 MCP 서비스를 보장하지 않는다. 개인 자료함·기존 클라이언트 설정·사용자 SwiftMcp 저장소는 변경하지 않았다.

### 28.9 온톨로지·플랫폼·명령 계약의 최종 코드 검토

2026-12-04, [Ontology Development 101][R1]과 CQ01–CQ15, 28절의 구현계획을 현재 작업 트리에 다시 대조했다. 이 지침은 용도에 맞는 모델 설계 원칙이며, 특정 직렬화 형식이나 전체 추론 엔진의 적합성 인증이 아니다.

| 검토 기준 | 코드 기반 판정 |
| --- | --- |
| 용도·범위·답할 질문 | 자료·개인 개념·생각·관계에 한정한다. `knowledgeGraph*`가 관계·경로·분류 질문을 처리하며 자료 검색과 구분된다. |
| 이름·동일성·클래스·개체 | stable recordID와 labels가 분리된다. concept/class/individual 및 broader/subclassOf/instanceOf를 구분하고 동명 자동 병합을 하지 않는다. |
| 속성·대상·제약 | predicate 정의의 허용 subject/object 종류, binary 형태, 고정 규칙, 불변 의미 digest를 검사한다. custom은 directOnly다. 계층 순환을 막되 임의의 자기 관계를 모두 금지하지 않는다. |
| 표현과 판단 | 직접 주장·계산 전제·조건·부정·철회·원문 현재성을 분리한다. 미기재·부분 결과를 거짓이나 검증 성공으로 바꾸지 않는다. |
| 작성·근거·변경 | userAuthored/modelProposal/automation 출처, 기존 ID와 state, exact quotation·source revision, CAS·receipt-first 복구를 유지한다. |
| 플랫폼·에이전트 | iOS/Mac 공통 앱 모델과 FolioSession이 같은 WikiWorkspace writer를 사용한다. Mac CLI·MCP는 동일 26개 catalogue와 공통 결과를 사용한다. iOS 내부 호출은 SDK, 외부 호출은 MCP다. |

실제 경로에서 다음 불일치를 수정했다.

| 문제와 영향 | 반영한 수정·근거 |
| --- | --- |
| 앱은 잘못된 관계를 profile commit 후 발견할 수 있었음 | `WikiAppModel+Knowledge.saveKnowledgeBinaryRelation`도 기존 `validateKnowledgeRelation`을 profile 저장 전에 호출한다. 수정 대상 revision·편집 가능 여부도 먼저 확인한다. 현재 custom predicate label을 저장하여 편집 후 “관계”로 바뀌지 않게 한다. 과거 primary receipt 관측 순서는 유지한다. |
| 원문 준비의 preview 문자열이 공통 object schema를 위반 | `FolioKnowledgeTools+Products.productPreview`를 `preview.after` 객체로 통일한다. 현재 원문은 revision으로 결속하고 같은 본문의 중복 반환은 줄인다. |
| 주장 필터가 paging 뒤 적용되어 빈 페이지·다른 종류 cursor 재사용 가능 | `FolioSession.knowledgeGraphNodes`에 기존 domain의 recordKinds를 전달한다. kind·query·document scope를 domain cursor에 결속한다. 잘못된 cursor/참조 형식은 입력 오류, 변경된 범위는 충돌이다. |
| SDK의 문서 범위가 CLI/MCP 지식 조회·내보내기에 없음 | find/read/query/graph/knowledgeJSONLD에 documentID를 연결한다. strict evidence scope를 그대로 사용하고 selectedDocumentID를 반환한다. 검색 근거에도 documentID·extraction을 반환해 제목으로 다시 찾는 단계를 없앤다. |
| 순수 원문 준비 실패가 orphan checkpoint·존재하지 않는 planID를 만들 수 있음 | create/edit/metadata/Markdown import는 순수 준비 성공 후 보관한다. activePlanID는 보관 성공 뒤만 부여하고 다른 동시 읽기의 오류에는 붙이지 않는다. OCR처럼 domain 작업을 남기는 준비는 deterministic recordID/path를 먼저 보관한다. ID를 붙인 최종 Markdown도 256 KiB 제한을 지킨다. |
| bootstrap intent에 프로세스 소유권이 없고 일부 host 오류는 envelope 밖으로 나감 | 기존 FolioRecoveryStore의 배타 소유권으로 bootstrap intent 갱신을 보호한다. 닫힌 host·접근 철회·사용 중·알 수 없는 명령도 공통 오류 결과로 반환한다. |
| 잠금의 Class C 조기 반환과 창별 수명이 외부 연결 정책과 다름 | 기존 문서 보존 정책을 유지하면서 잠금 callback에서 command gate를 먼저 철회한다. background/보호 데이터 불가 상태에서는 새 lease도 거부한다. 두 앱이 [App 수준 scenePhase](https://developer.apple.com/documentation/swiftui/scenephase)를 전달하여 여러 창의 공유 연결을 판단한다. |
| OCR 후보와 export의 한계 정보가 앱과 다름 | 근거의 extraction/producer와 quotationVerified를 보존한다. 이관 후보는 ocrUnreviewed·검증 false다. JSON-LD export의 diagnostics/omittedEvidenceIDs를 전달하고 private artifact 복사 후 이 호출의 임시 파일을 제거한다. |
| 순수 file_prepare가 파괴적 도구로 표시됨 | prepare의 destructiveHint를 false로 고치고 실제 실행의 파괴성 표시는 유지한다. 불필요한 준비 단계의 경고를 줄이며 새 선택 화면은 추가하지 않는다. |

근거는 `Sources/FolioCore/FolioKnowledgeTools*`·`FolioCommandHost`·`FolioSession+Commands`, `Sources/FolioUI/WikiAppModel+Knowledge`·`FolioAppCommandSource`·`WikiIOSLifecycle`, 두 앱 composition과 `AgentIntegration/Sources/FolioMCPAppUI`다. 별도 저장·검증 엔진, 구형 프로토콜 어댑터, 자동 재시도·문서 복제는 추가하지 않았다. 기존 v1 인용 decoder와 기존 파일/초안은 보존한다.

수정 경계의 고유 테스트 함수 10개를 선별했다. 앱 사전검증·custom label·출처 보존·lease 철회, 원문 준비 오류·파일/수입/내보내기·주장 paging, 문서 scope 및 실제 사용자 SDK MCP의 큰 원문 preview·metadata 준비를 확인했다. 범위 연결 뒤 그 source-scope 테스트와 MCP 결합 테스트를 다시 실행했고, bootstrap 소유권 변경은 기존 실제 CLI 흐름 하나로 확인했다. 전체 suite·변경 없는 TLS/OCR 추출 검사는 반복하지 않았다.

선별한 테스트 함수 10개와 iOS arm64 Simulator 앱(임시 서명), Mac arm64 앱(서명 생략), CLI/MCP 전체 제품 컴파일이 통과했다. 확인 로그는 `/tmp/folio-review-core-tests.log`, `/tmp/folio-review-scope-tests.log`, `/tmp/folio-review-mcp-final-tests.log`, `/tmp/folio-review-cli-tests.log`, `/tmp/folio-review-ios-build.log`, `/tmp/folio-review-mac-build.log`, `/tmp/folio-review-agent-build.log`다. 앞 절의 실기기·정식 서명·실제 iCloud·접근성·자연어 에이전트 수행 미확인 범위는 유지한다. 여러 창·잠금의 실제 기기 조작을 이번 코드 경계 검사로 인증하지 않는다.

## 참고 자료

### 연구·공식 표준

- R1: Noy & McGuinness, Ontology Development 101, 2001. 개념·속성·제약·competency questions.
- R2: Balog & Kenter, Personal Knowledge Graphs: A Research Agenda, ICTIR 2019, DOI 10.1145/3341981.3344241. 원 논문 공개본과 [Google Research 서지](https://research.google/pubs/personal-knowledge-graphs-a-research-agenda/).
- R3: Novak & Cañas, The Theory Underlying Concept Maps and How to Construct and Use Them, IHMC 2008.
- R4: Nesbit & Adesope, Learning With Concept and Knowledge Maps: A Meta-Analysis, 2006, DOI 10.3102/00346543076003413.
- R5: Kleppmann, Wiggins, van Hardenberg & McGranaghan, Local-first software, Onward! 2019, DOI 10.1145/3359591.3359737.
- R6–R11·R16–R17: 지정한 W3C 문서의 의미만 참고한다. 최신 표준 전체의 지원을 주장하지 않는다.
- R12–R15: 2026-12-03 확인한 공식 플랫폼·SQLite 자료. 제품별 예산과 화면 구성은 이 계획의 선택이다.

[R1]: https://protege.stanford.edu/publications/ontology_development/ontology101-noy-mcguinness.html
[R2]: https://storage.googleapis.com/gweb-research2023-media/pubtools/6358.pdf
[R3]: https://cmap.ihmc.us/docs/theory-of-concept-maps
[R4]: https://www.sfu.ca/~jcnesbit/research/NesbitAdesope2006.pdf
[R5]: https://www.inkandswitch.com/essay/local-first/
[R6]: https://www.w3.org/TR/2009/REC-skos-reference-20090818/
[R7]: https://www.w3.org/TR/2012/REC-owl2-primer-20121211/
[R8]: https://www.w3.org/TR/2017/REC-shacl-20170720/
[R9]: https://www.w3.org/TR/2006/NOTE-swbp-n-aryRelations-20060412/
[R10]: https://www.w3.org/TR/2013/REC-prov-o-20130430/
[R11]: https://www.w3.org/TR/2017/REC-annotation-model-20170223/
[R12]: https://developer.apple.com/design/human-interface-guidelines/tab-bars
[R13]: https://developer.apple.com/design/human-interface-guidelines/accessibility
[R14]: https://developer.apple.com/videos/play/wwdc2025/227/
[R15]: https://www.sqlite.org/lang_with.html
[R16]: https://www.w3.org/TR/2014/REC-rdf11-concepts-20140225/
[R17]: https://www.w3.org/TR/2020/REC-json-ld11-20200716/

### 현재 코드

[C1]: ../Vendor/KnowledgeKit/Sources/KnowledgeKitApple/WikiKnowledgeSources.swift
[C2]: ../Vendor/KnowledgeKit/Sources/KnowledgeKitApple/WikiKnowledgeConcepts.swift
[C3]: ../Vendor/KnowledgeKit/Sources/KnowledgeKitApple/WikiKnowledgeAssertions.swift
[C4]: ../Vendor/KnowledgeKit/Sources/KnowledgeKitApple/WikiKnowledgeAssertionComparison.swift
[C5]: ../Vendor/KnowledgeKit/Sources/KnowledgeKit/WikiOntology.swift
[C6]: ../Vendor/KnowledgeKit/Sources/KnowledgeKitApple/WikiRelationProposals.swift
[C7]: ../Vendor/KnowledgeKit/Sources/KnowledgeKitApple/WikiKnowledgeQuery.swift
[C8]: ../Vendor/KnowledgeKit/Sources/KnowledgeKitApple/WikiKnowledgeConceptLookup.swift
[C9]: ../Vendor/KnowledgeKit/Sources/KnowledgeKit/ProjectionDatabase.swift
[C10]: ../Vendor/KnowledgeKit/Sources/KnowledgeKitApple/WikiKnowledgeRecords.swift
[C11]: ../Sources/FolioCore/FolioSession.swift
[C12]: ../Sources/FolioUI/WikiIOSRootView.swift
[C13]: ../Sources/FolioUI/FolioKnowledgeConceptView.swift
[C14]: ../Vendor/KnowledgeKit/Sources/KnowledgeKitApple/WikiConflicts.swift
[C15]: ../Sources/FolioUI/FolioDraftRepository.swift

### Utopia 비교 소스

[U1]: https://github.com/deeplethe/utopia/blob/1f0de34c249f7897cde465592f6953335eda556c/crates/utopia-store/src/materialize.rs
