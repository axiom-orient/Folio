# Folio SwiftPM SDK

Folio SDK는 Apple 앱에서 개인 개념과 주장을 기록하고, 원문에서 관계 후보를 찾고, 채택한 지식과 그 근거를 조회하는 라이브러리입니다. Swift tools 6.3과 Swift 6을 사용합니다. SDK와 독립 온톨로지 패키지는 모두 iOS·iPadOS 17 이상을 지원합니다. Mac에서는 SDK는 macOS 27, 독립 패키지는 macOS 13부터 사용할 수 있습니다.

## 제품과 의존 방향

| 제품 | 책임 |
| --- | --- |
| [`FolioOntology`](KNOWLEDGE_PLATFORM_IMPLEMENTATION.md#독립-코어) | 개념·명제·관계 정의, 모순 판별과 분류 추론. 저장소와 모델 의존성 없음 |
| `FolioCore` | 자료함 세션, 개인 지식 조회, 기기 내 개념·주장·관계 제안, 원문 검색·저장과 복구 |
| `FolioSDKUI` | 호스트가 만든 세션을 표시하는 선택형 SwiftUI 문서 목록·검색·편집 화면 |
| `FolioOCR` | 호스트가 명시적으로 추가하는 로컬 한국어·영어 모바일 OCR. CPU 실행·고정 모델·원문 위치 관측 |
| `FolioSemanticModels` | 명시적으로 추가하는 한국어·영어 임베딩·관련성 모델과 자산 |
| `FolioUI` | Folio 앱의 자료함·전송·연동 화면 |
| `FolioKnowledge`·`FolioKnowledgeApple` | 기존 앱과 어댑터가 사용하는 이름이 분리된 원문 처리 기반 모듈. SDK의 원문 writer도 이 구현을 사용 |

`FolioCore`는 `FolioUI`, 근거리 전송, SEMI, 예제 앱에 의존하지 않습니다. `FolioSDKUI`는 `FolioCore`와 `FolioOntology`에 의존하며 저장소를 생성하거나 앱 전역 모델을 만들지 않습니다. 루트 manifest는 sibling checkout·환경변수 기반 패키지 경로를 사용하지 않습니다. 필요한 기반 소스는 같은 패키지의 `Vendor/` 타깃이고, 원격 의존성은 swift-markdown 0.9.0, Yams 6.2.2, ZIPFoundation 0.9.20으로 고정했습니다.

원본 모듈과 다른 호스트의 의존성이 충돌하지 않도록 모듈 이름을 `FolioKnowledge`, `FolioKnowledgeApple`, `FolioKnowledgeSQLite`, `FolioNearbyTransport`로 바꿨습니다. 원본 폴더 이름·고지·체크섬과 조정 내역은 [Vendor](../Vendor/README.md)에 있습니다. 기존 sibling KnowledgeKit·Acornry 저장소는 수정하지 않습니다.

Mac의 SEMI 연결은 `MacIntegration` 어댑터에 남습니다. `MacApp` 개발 패키지와 `Folio.xcodeproj`가 이를 앱에 조합합니다. SDK 소비 앱은 `FOLIO_SEMI_SDK_PATH`나 SEMI checkout이 필요하지 않습니다.

v0.5.0부터 `FolioUI`도 검색 모델 제품에 의존하지 않습니다. `WikiAppModel(knowledgeSearchProviders:)`와 Mac composition은 SDK와 같은 provider 계약을 받습니다. 기본값은 모델 없음이며 지원하지 않는 뜻 검색 선택은 표시하지 않습니다. 기존 Mac·iOS 앱 진입점은 E5·MiniLM을 명시 주입해 기존 기능을 유지합니다. OCR 의존성과 모델 번들 제거는 별개의 문제입니다. 이 경계 분리만으로 배포 앱 크기나 실행 메모리가 줄었다고 해석하지 않습니다.

기존에 `WikiAppModel()`만 생성하던 별도 호스트에서 뜻 검색을 유지하려면 `FolioSemanticModels` 제품을 앱에 추가하고 `knowledgeSearchProviders`로 모델 쌍과 필요한 정책을 전달합니다. 기본 키워드 검색과 개인 지식 조회는 생성 모델을 호출하지 않습니다.

## 소비 방법

Xcode의 Add Package Dependencies에서 배포된 Folio 저장소 URL과 버전 요구사항을 지정하고 `FolioCore`, 필요한 경우 `FolioSDKUI`를 앱 타깃에 추가합니다. 이 문서는 v0.9.0 기준입니다. 작성자와 모델의 출처를 나타내는 `KnowledgeProvenance`를 직접 사용하는 타깃은 `FolioKnowledge`를 추가하고 가져옵니다. 출처가 잘못되면 `WikiError.invalidSource`를 던집니다. 개념 종류·관계 정의·명제 타입을 직접 쓰는 타깃에는 `FolioOntology`도 추가합니다. 공개 배포 파일과 빌드는 [릴리스 안내](RELEASE.md)를 따릅니다.

개발 중에는 한 Folio checkout만 local package로 추가해도 됩니다. [독립 예제](../Examples/FolioSDKHost/README.md)의 `.package(path: "../..")`는 이 개발 소비를 보여 주며 루트 SDK가 예제에 의존하는 것은 아닙니다. 버전 기반 소비를 위해 루트 SDK 그래프에는 filesystem package dependency가 없습니다.

## iPhone 앱에서 화면 재사용

`FolioUI`의 `WikiRootView(model: model)`은 자료와 지식을 함께 표시합니다. Runo처럼 이미 열린 자료함만 보여 주려면 같은 모델과 연결한 창을 `attachedWindow:`로 전달합니다.

- 앱에서 색을 관리하면 `WikiRootView(model: model).environment(\.folioPalette, palette).tint(palette.accent)`로 [FolioPalette](../Sources/FolioUI/FolioTheme.swift)를 주입합니다. 이 방식은 별도 테마 설정을 저장하지 않습니다.
- 기본 테마 선택을 쓰려면 루트에 `.folioAppearance()`를 한 번 적용합니다. `FolioAppearancePicker()`는 해당 앱의 색과 밝기 모드를 저장합니다. [Runo 앱](../../runo/Apps/Runo/RunoApp.swift)은 이 색을 대화 화면에도 전달합니다.

## 호스트가 정하는 저장소

```swift
import FolioCore

@MainActor
func openLibrary(sourceURL: URL, hostStateURL: URL) async throws -> FolioSession {
  let configuration = try FolioConfiguration(
    stateDirectory: hostStateURL,
    namespace: "com.example.Research.documents"
  )
  let session = FolioSession(configuration: configuration)
  try await session.openWorkspace(at: sourceURL)
  return session
}
```

`sourceURL`은 `_workspace.md`와 `notes/`를 포함한, 호스트가 접근을 허용받은 원문 폴더입니다. `hostStateURL`은 그 호스트의 SDK 전용 로컬 상태 폴더입니다. 두 경로는 서로 포함할 수 없습니다. 원문을 SDK 상태 폴더 안에 두거나 SDK 상태를 원문 아래에 두면 열기를 거부합니다.

설정과 세션 생성은 기존 폴더를 이관하거나 파일을 생성하지 않습니다. `openWorkspace`가 전달받은 원문을 열고 지정 상태 폴더에 색인·복구 상태를 준비합니다. `createWorkspace(at:name:)`는 호스트가 명시 호출할 때 새 원문 디렉터리를 만듭니다. 이미 존재하는 디렉터리를 병합하거나 덮어쓰지 않으며 실패 후 생긴 부분 자료도 자동 삭제하지 않습니다.

상태 범위는 호스트 namespace, 정규화된 원문 위치, 로컬/iCloud 위치 구분, iCloud 계정, 작업공간 ID를 사용합니다. 동일 UUID의 다른 위치·계정 자료함에 초안을 자동 귀속하지 않습니다. 상태 루트와 파생 경로의 심볼릭 링크·비정상 파일 유형은 디렉터리나 잠금 파일 생성 전에 거부합니다. 설정 뒤 경로가 원문 안으로 바뀐 경우도 그대로 거부합니다. 동일 범위의 복구 파일은 한 세션이 소유하며 중복 세션은 상태 사용 중 오류를 받습니다. namespace나 원문 폴더 위치를 바꾸면 별도 범위가 됩니다. 기존 범위의 초안을 지우거나 새 범위로 임의 이관하지 않으므로 호스트가 이전 설정과 파일을 보존해야 합니다.

SDK는 기존 Folio 앱의 Application Support·UserDefaults·Keychain을 탐색하지 않고 `SourceWiki` 폴더나 이전 초안을 이관하지 않습니다. 기존 앱의 이관 흐름은 앱 셸에 남아 있습니다. 기존 `WikiAppModel(migrateLegacyStorage: false)` 옵션도 iOS 준비 경로까지 전달해 이관 호출을 건너뜁니다. 이는 앱 셸의 호환 동작이며 새 SDK가 그 저장소를 가져온다는 뜻은 아닙니다. 호스트가 자기 앱의 기존 데이터를 이관하려면 별도 명시 작업으로 계획하고 원문·초안·영수증을 보존해야 합니다.

## 검색

`search(query)`는 처음 50개 결과를 반환하는 편의 API입니다. 전체 결과는 `searchPage(query, continuation:)`의 `nextContinuation`이 없어질 때까지 이어서 조회합니다. 각 페이지는 전체 개수, 검색 범위의 완전성, 진단을 반환합니다. continuation은 세션·검색어·원문 버전·정렬에 묶이며 원문이 바뀌면 재검색을 요구합니다. SDK UI는 더 보기와 불완전 검색 안내를 표시합니다.

`prepareKnowledgeIndex()`와 `knowledgeAnswer(_:documentID:useSemantic:conceptID:)`는 Markdown과 문서에 연결된 PDF를 블록 색인에서 검색합니다. 호스트가 선택한 로컬 OCR으로 스캔 페이지와 본문이 있는 페이지의 이미지 영역을 읽습니다. `documentID`를 지정하면 해당 문서와 연결된 PDF로 범위를 제한합니다. 기본 `useSemantic: false`는 embedding·관련성 모델을 호출하지 않는 키워드·개념 검색이며 기존 호출을 유지합니다. 이미지 PDF의 문자 추출에는 선택한 OCR이 필요합니다.

호스트가 뜻 검색을 제공하려면 `FolioConfiguration.knowledgeSearchProviders`에 기존 `WikiSemanticEmbedding`·`WikiSemanticRelevance` 쌍을 주입하고 요청에 `useSemantic: true`를 지정합니다. 모델이 없으면 명시적으로 거부하며, 검사하지 않은 벡터 후보나 키워드 결과로 몰래 대체하지 않습니다. 앱과 SDK는 같은 `WikiKnowledgeQuery`를 사용합니다. `FolioCore`는 모델 패키지를 필수 의존성으로 추가하지 않습니다. 호스트가 선택한 원격 provider의 전송 동작은 호스트가 별도로 허용해야 합니다.

```swift
import FolioSemanticModels // 이 호스트가 내장 로컬 모델을 선택한 경우에만 추가

let configuration = try FolioConfiguration(
  stateDirectory: hostStateURL,
  namespace: "com.example.Research.documents",
  knowledgeSearchProviders: .init(
    embedding: MultilingualE5Embedding(),
    relevance: MultilingualMiniLMRelevance()
  )
)
let session = FolioSession(configuration: configuration)
try await session.openWorkspace(at: sourceURL)
let result = try await session.knowledgeAnswer("식물이 빛을 이용하는 과정", useSemantic: true)
```

provider는 호스트 소유이며 원문 읽기·쓰기·승인 권한을 받지 않습니다. 자료함 변경과 `close()`는 기존 query의 자원 반환을 호출하므로 provider는 반환 후 다시 사용할 수 있어야 합니다. 모델을 기다린 뒤에도 원문 접근·버전·취소를 재검사합니다. 모델 연결 자체는 벡터·초안·원문·영수증을 삭제하지 않습니다.

뜻 검색의 `WikiSemanticSearchPolicy`는 모델 전체 ID·벡터 차원·관련성 모델 ID와 거절 기준을 함께 고정합니다. 정확히 일치하는 내장 E5·MiniLM 조합은 기존 `.folioE5MiniLM` 정책을 사용합니다. 다른 모델은 `FolioKnowledgeSearchProviders(..., policy:)`에 해당 모델의 명시적 정책을 제공해야 하며, 없거나 ID·차원이 다르면 색인 준비·OCR·모델 호출 전에 거부합니다. 키워드 요청에는 이 정책 검사를 강제하지 않습니다. 새 정책은 기존 벡터와 혼합하지 않도록 전체 설정 fingerprint를 캐시 identity에 포함합니다. 사용자 지정 기준은 호스트의 보정 결과이며 Folio의 정확도 인증이 아닙니다.

`WikiKnowledgeAnswer.evidence`는 원문 기반의 검색 결과입니다. `pdfRegion?.kind == .ocrUnreviewed`인 항목에는 스캔 인식 표시를 붙이고 `coverage`의 추출 누락·검색 범위를 함께 표시합니다. `readKnowledgeEvidence(_:)`와 `previewKnowledgePDF(_:)`는 원문 권한과 revision을 다시 검사합니다. PDF 미리보기는 검증된 Data snapshot과 페이지·영역 좌표를 제공합니다. 원문 폴더 변경·계정 접근 상실·세션 닫힘 뒤 기존 인용으로 새 원문 읽기를 수행할 수 없습니다. 여러 자료는 순서대로 검사합니다. [PDF 추출과 원문 확인](PDF_EVIDENCE.md)

### 원문과 저장한 주장 한 번에 찾기

`knowledgeLookup(_:documentID:useSemantic:conceptID:)`는 같은 요청으로 `WikiKnowledgeLookup`을 반환합니다. `answer`는 기존 `WikiKnowledgeAnswer`이고 `assertions`는 현재 원문·개념 binding을 확인한 accepted 기록 목록입니다. 검토한 별칭이 하나의 개념으로 해소되면 그 ID에 연결한 주장을 최대 20개 읽습니다. 개념이 해소되지 않으면 주장·조건·값·단위·판본의 대소문자 무시 literal substring으로 찾습니다. 주장 전체에 대한 임의 자연어 의미 검색이나 논리 추론은 아닙니다. 상세 단위·판본 필터는 기존 `knowledgeAssertions`를 사용합니다.

통합 검색에서는 채택된 정정이 가리키는 이전 기록을 현재 답에서 제외합니다. 정정문에 원래 검색어가 없어도 과거 답을 다시 보여주지 않습니다. 변경안이 갈라지면 관련 기록을 현재 답에서 빼고 결과가 불완전함을 알립니다. 전체 주장 목록은 이력 대조를 위해 원문 검사를 통과한 과거 기록도 유지합니다. 수신하지 못한 파일이나 확인할 수 없는 판본의 내용은 보장하지 않습니다.

```swift
let found = try await session.knowledgeLookup("thermal conductivity", documentID: bookID)
if found.answer.concepts?.isAmbiguous == true {
  // choices를 구별해 보여 주고, 선택한 conceptID로 같은 요청을 실행한다.
}
for record in found.assertions?.records ?? [] {
  // statement.origin, conditions/value/unit/edition과 각 sourceEvidence를 보존해 표시한다.
  let originals = try record.assertion.sourceEvidence(for: record.assertion.statement)
  // originals의 PDF/Markdown preview를 기존 reader로 연다.
}
```

동명 개념이 미선택이면 `assertions == nil`이며 주장을 자동 통합하지 않습니다. 빈 목록과 읽기 불완전 상태는 `assertions.complete`·`diagnostics`로 구별합니다. 자료를 지정하면 모든 근거가 그 자료에 속한 주장만 반환합니다. 임베딩 대기 중 기록/근거가 바뀌면 기존 결과를 채택하지 않습니다. 원문 발췌와 작성한 해석, 사용자 채택과 사실의 진위를 구별하며 `atomicSnapshot`은 false입니다. 조회는 새 note·proposal·receipt·쓰기 승인을 만들지 않습니다. 기존 source-only `knowledgeAnswer`의 의미와 Codable 형식은 유지합니다.

v0.5.1의 선택형 Mac SEMI 어댑터도 기존 `wiki.knowledge_search`의 `include_assertions: true`로 같은 통합 reader를 호출합니다. 새 tool을 고르거나 별도로 `wiki.assertions`를 호출할 필요가 없습니다.

```json
{"question":"열전도율","document_id":"book","include_assertions":true}
```

응답의 `answer`는 원문 조회이며, 선택 가능한 경우 `assertions`는 기존 `wiki.assertions`와 같은 inventory 형태(`assertions` 배열·fingerprint·diagnostics·complete)입니다. 동명 미선택은 inventory를 생략하고, 확정된 빈 목록과 구별합니다. 두 부분의 원문 scope·개념 binding·현재성 검사를 공유합니다. 응답 전체는 기존 128 KiB 한도이며 필요하면 주장 전체만 생략하고 `complete: false`와 진단을 반환합니다. 문구·근거·좌표를 잘라 넣지 않으며 원문과 최소 진단조차 함께 들어가지 않으면 명시 거부합니다. 이 wire 크기는 메모리 사용량 기준이 아닙니다.

옵션 생략 또는 false는 기존 source-only 응답 형태를 유지합니다. 선택형 어댑터와 SEMI SDK는 기본 앱·모바일 SDK의 필수 의존성이 아닙니다. 자동 승인·원문 쓰기·새 영수증은 이 읽기 옵션에서 발생하지 않습니다.

### 선택 PDF의 읽기 전용 구조

`knowledgePDFStructure(_:)`는 현재 PDF 근거를 검증한 뒤 Apple Vision의 `RecognizeDocumentsRequest`를 직접 사용합니다. 근거에 embedded image ID가 있으면 그 이미지 전체만, 지역 근거이면 그 범위만, 지역 정보가 없으면 해당 한 페이지만 인식합니다. 결과의 `scopeBounds`, 표·셀 `bounds`는 기존 인용과 같은 unrotated crop-box 정규화 좌표입니다. 셀의 `rowRange`·`columnRange`는 인식된 표 안의 인덱스와 병합 범위이며, 문서에 인쇄된 행 번호나 머리글 역할을 추정하지 않습니다.

```swift
let structure = try await session.knowledgePDFStructure(pdfEvidence)
for table in structure.tables {
  for cell in table.cells {
    // cell.text, cell.rowRange, cell.columnRange, cell.bounds
  }
}
let original = try await session.previewKnowledgePDF(structure.focus)
```

표 인식과 셀 분해는 플랫폼 라이브러리가 담당합니다. Folio는 기존 raster·역좌표 변환·원문 검사를 재사용합니다. 기존 OCR producer·group index·저장 인용을 재작성하거나 새 구조를 기본 검색 색인에 중복 추가하지 않습니다. 이 API의 셀은 `ocrUnreviewed`인 관측값이며 `WikiKnowledgeEvidence`나 저장 승인으로 승격되지 않습니다. 구조의 좌표는 `original.data`를 표시하는 호스트가 같은 페이지에 겹쳐 볼 수 있습니다. 값·단위·수식의 의미는 원문에서 별도로 검토해야 합니다.

문서 인식 중에는 같은 workspace의 추가 구조 요청을 거부하고, 실제 요청이 끝날 때까지 작업 상태를 유지합니다. 요청 뒤 접근·원문·취소를 재검사합니다. 출력이 1,000셀을 넘으면 셀 전체 단위의 부분 결과와 진단을 반환합니다. `complete`는 선택 범위의 처리 상태이며 표의 부재·OCR 정답·문서 전체의 이해를 증명하지 않습니다. [Apple 문서 구조 API](https://developer.apple.com/documentation/vision/recognizedocumentsrequest.md)

### 저장한 주장 나란히 읽기

`compareKnowledgeAssertions(conceptID:documentID:query:limit:)`는 선택한 accepted 개념의 현재 주장 레코드를 기존 조회·원문 검사로 읽습니다. 결과는 기존 `records`를 그대로 보존하고 `differingFacets`와 `missingFacets`를 구별합니다. 비교 항목은 주장 문구·호출자 극성·조건·값·단위·판본입니다. 차이는 미기재를 제외한 원문 UTF-8과 조건 배열 순서의 차이이며 단위 환산·의미 동치·자동 상충 판정을 수행하지 않습니다.

```swift
let comparison = try await session.compareKnowledgeAssertions(conceptID: knownConceptID)
// comparison.records: 원문 인용과 작성한 해석을 보존한 기존 레코드
// comparison.differingFacets / missingFacets / diagnostics / complete
```

미기재 조건은 무조건을 뜻하지 않으며, 빈 차이 집합은 같은 사실이라는 인증이 아닙니다. 두 개 미만의 결과도 그대로 반환합니다. `complete`는 한도·진단을 포함한 조회 처리 범위이고 비교 요구 충족과 구별합니다. `documentID`가 있으면 근거 전체가 그 자료 안에 있는 주장만 반환합니다. 이미 오래된 주장은 제외·진단과 불완전 상태를 남기고, 조회 후 새로 바뀐 원문·레코드·개념은 반환 전에 거부합니다. 여러 파일은 순서대로 검사하므로 `atomicSnapshot`은 false입니다. 비교는 원문·승인·작업·영수증을 쓰지 않으며 기존 파생 색인 갱신은 발생할 수 있습니다.

### 원문에 연결된 개념 · 2026-11-28

`knowledgeAnswer(_:documentID:conceptID:)`는 선택 자료를 추출 전에 확정하고 선택 밖의 정상 캐시·벡터를 보존합니다. 현재 전체 inventory의 scan/hash 재확인은 유지하므로 선택 밖의 파일 I/O 전체를 생략한다는 뜻은 아닙니다. 빈 범위와 없는 문서를 전체 검색으로 확대하지 않습니다.

채택한 Concept의 한·영 이름·별칭은 모델 없는 검색에도 사용합니다. 일반 문서 aliases는 기존 문서 이름의 의미를 유지합니다. optional `answer.concepts`는 가능한 의미·선택·확장 완료 여부를 반환합니다. 동명 개념이 있으면 그중 선택한 ID를 같은 질문의 `conceptID`로 전달합니다. 이미 ID를 아는 경우 `readKnowledgeConcept(id:)`가 개념과 현재 검증한 원문 근거를 직접 반환하므로 재검색이 필요 없습니다.

```swift
import Foundation
import FolioOntology
import FolioKnowledge
import FolioKnowledgeApple

let found = try await session.knowledgeAnswer("thermal conductivity")
if let evidence = found.evidence.first {
  let concept = WikiKnowledgeConcept(id: UUID().uuidString.lowercased(), domain: "재료",
    labels: [ConceptLabel(language: "ko", preferred: "열전도율", aliases: ["thermal conductivity"])],
    mentions: [WikiKnowledgeConceptMention(evidence: evidence)])
  let operation = UUID()
  let plan = try await session.prepareKnowledgeConcept(concept, operationID: operation)
  // 호스트가 정확한 내용의 저장 의도를 확인한 뒤 같은 plan을 실행합니다.
  let receipt = try await session.executeKnowledgeConcept(plan)
  let current = try await session.readKnowledgeConcept(id: concept.id)
}
```

기존 개념에 별칭·근거를 추가할 때는 그 record의 `relativePath`와 `revision`을 prepare의 `relativePath`·`expectedRevision`으로 넘깁니다. ID·다른 Mention·unknown JSON을 보존하는 CAS 갱신이며 이름만으로 자동 병합하지 않습니다. draft와 accepted를 구별하고 원문 근거 없는 draft는 검색 확장에 사용하지 않습니다.

저장 결과가 불확실하면 같은 `operationID`의 `knowledgeConceptOperationStatus`를 관측합니다. `operation`은 기존 writer의 역사적 결과, `sourceObserved`는 요청한 파일 바이트의 현재 관측, `currentness`는 인용한 원문 근거의 상태입니다. 세 값을 합쳐 사실성 배지로 사용하지 않습니다. 미확정 상태에서 새 작업을 자동 생성하거나 execute를 재실행하지 않습니다. 원문이 바뀌어도 과거 commit의 관측은 유지합니다. [구현 범위와 보존 계약](KNOWLEDGE_PLATFORM_IMPLEMENTATION.md)

### 주장·조건·값·단위·판본 · O3

`WikiKnowledgeAssertion`은 한 주장과 `conceptIDs`, 조건, 선택적인 값·단위·판본, 원문 근거를 묶습니다. 각 항목의 `WikiKnowledgeAssertionText`에는 표현, `quoted` 또는 `interpretation` 구분, 실제 근거 ID와 원문 문구가 들어갑니다. 근거 역할은 `support`, `context`, `refute`입니다. 문맥이나 반박만으로 주장을 지지한 것으로 처리하지 않습니다. `polarity`의 기본값은 `unspecified`이며, 다른 값도 호출자의 분류입니다.

직접 인용은 원문의 연속된 UTF-8 표현을 유지합니다. 숫자의 부호·소수점·지수를 잘라 다른 값으로 만들거나 단어의 일부를 단위로 사용하는 입력은 거부합니다. 값·단위·판본은 직접 인용만 허용합니다. 직접 인용한 값은 주장 표현 자체에도 있어야 합니다. 이 항목들과 직접 인용한 조건은 주장의 지지 근거와 같은 실제 원본의 자료함 범위·경로·해시에 연결돼야 합니다. 표의 값, 헤더의 단위, 표지의 판본은 같은 PDF 안의 서로 다른 근거로 지정할 수 있습니다. 이 검사는 추적 가능성과 표현의 보존을 확인하며, 표의 의미·문장의 논리적 함의·객관적 참임을 인증하지 않습니다. 해석은 명시적으로 구분해 표시해야 합니다.

ID를 알면 `readKnowledgeAssertion(id:)`로 바로 읽습니다. 목록은 `knowledgeAssertions(conceptID:documentID:unit:edition:query:limit:)`로 조회하며 검색 모델이 필요 없습니다. 단위는 대소문자를 보존해 일치시키고, 판본과 `query`는 Unicode 정규화 후 대소문자를 구분하지 않습니다. `query`는 주장·조건·값·단위·판본의 부분 문자열 검색입니다. `documentID`를 지정하면 전체 근거 묶음이 그 문서에 속한 주장만 반환합니다. 채택된 주장만 목록에 포함되며, 원문이나 연결 개념이 바뀐 레코드는 진단과 함께 제외됩니다. `complete`와 `diagnostics`도 확인합니다.

```swift
let saved = try await session.knowledgeAssertions(unit: "W/(m K)", limit: 20)
if let record = saved.records.first, let field = record.assertion.unit {
  // 첫 번째 근거 전체가 아니라 이 단위를 실제로 포함한 근거를 선택합니다.
  if let original = try record.assertion.sourceEvidence(for: field).first {
    let text = try await session.readKnowledgeEvidence(original)
    if original.source.kind == .pdf {
      let preview = try await session.previewKnowledgePDF(original)
      // 호스트 viewer에 검증된 preview의 Data·페이지·영역을 전달합니다.
    }
  }
}
```

주장 저장도 `prepareKnowledgeAssertion(_:relativePath:expectedRevision:operationID:)` 후 승인된 같은 계획을 `executeKnowledgeAssertion(_:)`으로 실행합니다. 기존 레코드 수정에는 반환된 경로와 revision을 전달합니다. 공통 Concept/Assertion writer가 원문과 연결 개념의 현재 revision, 계획의 경로·내용을 다시 확인합니다. 저장 결과가 불확실하면 같은 작업의 `knowledgeAssertionOperationStatus(operationID:)`만 조회합니다. 그 결과의 `operation`, `sourceObserved`, `currentness`는 앞의 개념 저장과 같은 서로 다른 의미를 유지합니다. 원문 책·논문은 수정하지 않으며, 저장한 주장을 독립적인 1차 출처로 다시 색인하지 않습니다.

`conceptBindings`에 연결 개념의 경로·판본과 의미를 식별하는 해시를 기록합니다. 저장 준비와 실행 사이에 파일이 바뀌면 저장을 중단합니다. 저장 후에는 같은 ID와 경로에서 이름·별칭만 바뀌어도 주장을 계속 읽을 수 있습니다. 종류·분야·정의·정의로 채택한 인용문이 바뀌면 다시 검토해야 합니다. 의미 해시가 없는 이전 기록은 파일 판본이 일치해야 합니다. 채택 상태와 원문 근거는 계속 확인합니다. 검토한 호출자가 기존 주장 경로·revision을 사용해 명시적으로 CAS 갱신하면 현재 개념에 다시 연결할 수 있습니다. 주장 노트의 생성된 Markdown 구간도 typed 메타데이터와 일치해야 합니다. 일반 원문 편집으로 둘이 달라진 파일은 보존하지만 typed 읽기·저장은 거부하므로 내용을 검토해 복구해야 합니다. 새 assertion 경로를 추가하면서 기존 `ConceptOperations` v1의 작업 필드·근거 digest는 유지합니다.

필요한 문맥은 `knowledgeEvidenceContext(_:limit:)`로 더 읽습니다. 기본 8개, 최대 16개이며 Markdown은 해당 구획과 이웃 구획, PDF는 선택한 페이지를 대상으로 합니다. OCR 이미지가 지정된 근거는 그 이미지의 인식 범위를 유지합니다. 반환된 `complete`는 이 제한된 주변 범위의 누락 여부이며, 책 전체나 표의 의미 구조를 완전히 읽었다는 뜻이 아닙니다. [PDF 위치와 해석 범위](PDF_EVIDENCE.md)

개념만 바뀐 주장은 `reviewKnowledgeAssertion(id:)`로 별도 검토합니다. 유효한 원문과 기존 주장, 변경된 개념의 현재 내용, `currentConceptRevisions`를 반환하며 현재 지식 조회와 구별합니다. 원문까지 바뀌면 검토 조회도 거부하며 인용을 자동 갱신하지 않습니다. 화면에서 확인한 개념 버전을 아래처럼 저장 준비에 전달하면, 검토 뒤 개념이 다시 바뀐 경우 거부합니다. 사용할 수 없는 개념은 명시적으로 연결을 해제한 뒤 저장합니다.

```swift
let review = try await session.reviewKnowledgeAssertion(id: assertionID)
// 호스트가 주장과 현재 개념 내용을 표시하고 사용자의 저장 의도를 받은 뒤:
let plan = try await session.prepareKnowledgeAssertion(review.record.assertion,
  relativePath: review.record.relativePath, expectedRevision: review.record.revision,
  expectedConceptRevisions: review.currentConceptRevisions, operationID: UUID())
// 승인된 plan만 executeKnowledgeAssertion에 전달합니다.
```

앱의 반복 저장 검사는 `matchingKnowledgeAssertion(_:)`로 정확한 typed 내용을 원문 레코드 전체에서 대조합니다. 목록의 첫 100개를 읽고 나머지가 없다고 추정하지 않습니다. `contentDigest()`는 배정된 `recordID`만 제외하며 근거 버전·역할·해석 구분·조건은 유지합니다. 같은 내용은 현재 원문과 개념을 다시 검증해 재사용합니다. 읽지 못한 기록이 있어 부재를 확인할 수 없으면 새 파일을 만들지 않습니다.

### 개인 지식과 관계

`relations`는 저장된 관계를 보여 줍니다. `conflicts`와 추론에는 원문과 연결을 확인한 관계만 사용합니다. `inventory.recordCurrentness`가 `.changed` 또는 `.inaccessible`인 관계는 재확인이 필요합니다.

`knowledgeContext(_:conceptID:)`는 전체 자료함에서 채택한 개념의 이름과 별칭을 찾습니다. 일치하는 후보가 1,000개를 넘으면 일부만 반환하며 자동 선택하지 않습니다. ID를 지정하면 그 개념에서 이름이 일치하는지 직접 확인합니다. 원문이 없는 개인 개념도 포함합니다. 자료를 지정해 인용과 출처 있는 주장을 찾을 때는 `knowledgeLookup`을 사용합니다.

```swift
let result = try await session.knowledgeContext("인출 연습")
if let concept = result.concept {
  print(concept.domain, concept.definition?.text ?? "")
  for claim in result.claims { print(claim.statement.text, claim.conditions) }
  for relation in result.relations {
    let state = result.inventory?.recordCurrentness[relation.id]
    print(relation.id, relation.polarity, state?.rawValue ?? "unknown")
  }
  for member in result.classification { print(member.subject.labels, member.direct) }
  for conflict in result.conflicts { print(conflict.affirmed, conflict.negated) }
  for inference in result.inferences {
    print(inference.predicate.label, inference.object.labels)
    for premise in inference.premises { print(premise.statement.text) }
  }
} else {
  for choice in result.choices { print(choice.id, choice.name, choice.domain) }
}
if !result.complete { print(result.diagnostics) }
```

선택한 뜻으로 다시 읽을 때 `session.knowledgeContext("인출 연습", conceptID: choice.id)`를 사용합니다. 직접 기록의 인용은 `readKnowledgeEvidence`로 열어 현재 원문과 대조합니다. [기록과 추론의 범위](KNOWLEDGE_PLATFORM_IMPLEMENTATION.md)

**원본에서 개념·주장·관계 제안 받기**

`knowledgeSuggestionOverview()`는 현재 원본별 대기 건수와 진행 상태만 읽습니다. `analyzeKnowledgeLibrary()`는 미완료 원본을 차례로 분석합니다. 중단하면 마지막으로 저장된 배치까지 남습니다. 개별 원본의 실패는 `diagnostics`로 돌려줍니다. `entries`에서 원본을 고르고 `knowledgeSuggestionReview(for:)`로 제안을 확인합니다. 이 단계에서는 지식 기록을 쓰지 않습니다.

원본 하나씩 분석하려면 다음 호출을 사용합니다.

```swift
let sources = try await session.knowledgeSuggestionSources(documentID: documentID)
for source in sources {
  let review = try await session.generateKnowledgeSuggestions(for: source)
  for item in review.candidates where item.state == .reviewable {
    print(item.id, item.evidence.text)
  }
}
```

기본 추출기 `FolioOnDeviceKnowledgeSuggestions`는 iOS·iPadOS 26.4 이상에서 Apple Intelligence의 기기 내 모델을 사용합니다. `checkAvailability()`로 OS, 기기, 설정, 모델 준비 상태를 확인할 수 있습니다. 생성할 수 없어도 기존 제안의 검토와 채택은 가능합니다. 다른 추출기는 `WikiKnowledgeSuggestionProvider`를 구현해 `provider:`에 전달합니다. 온라인 모델로 자동 전환하지 않습니다.

PDF 표·문서 구조를 인식하는 `knowledgePDFStructure(_:)`와 `inspectKnowledgePDFTables(for:pageIndex:)`는 iOS·iPadOS 26 미만에서 `WikiError.unavailable`을 반환합니다. 일반 텍스트 인식과 저장한 인용 열기는 계속 사용할 수 있습니다.

기존 개념에 새 위치를 채택할 때는 `linkConcept(id:revision:as:)`에 검토한 개념 판본과 `.mention` 또는 `.mentionAndAlias`를 전달합니다. 같은 원문의 이전 판본에 연결된 위치는 레코드의 `supersededMentions`에 보존하고 계산에서 제외합니다. `.reference`는 근거를 바꾸지 않습니다. 정의에 쓰인 인용이나 다른 원문의 유효하지 않은 인용은 별도 검토가 필요합니다.

한 번에 기본 8개 배치를 처리합니다. `finished`가 거짓이면 같은 원본으로 다시 호출해 이어갑니다. 완료 뒤에도 `incomplete`가 참일 수 있으므로 `pdfInputIssues`와 함께 확인합니다. `knowledgeSuggestionReview(for:)`는 기존 결과를 읽습니다. 사용자가 원문을 확인한 뒤 `reviewKnowledgeSuggestion(_:source:decision:)`으로 기존 개념 연결, 새 개념 작성, 주장·관계 채택 또는 제외를 선택합니다. `.acceptClaim(conceptID:revision:)`에는 사용자가 연결한 개념의 ID와 검토한 판본을 전달합니다. `.acceptRelation`에는 양쪽 개념의 판본을 전달합니다.

`candidate.proposedKind(in: review.candidates)`는 활성 관계가 허용하는 종류가 하나일 때만 그 종류를 제안합니다. `.linkConcept(id:revision:)`은 기존 개념을 수정하지 않습니다. 근거 위치를 더할 때는 `as: .mention`, 별칭까지 더할 때는 `as: .mentionAndAlias`를 선택합니다. 두 경우 모두 개념의 판본이 바뀔 수 있습니다.

**직접 작성**

```swift
import FolioCore

let concept = FolioKnowledgeConcept(id: UUID().uuidString.lowercased(), domain: "내 학습",
  labels: [.init(language: "ko", preferred: "회상 연습", aliases: ["인출 연습"])], mentions: [],
  nodeKind: .concept,
  definition: .init(text: "답을 보지 않고 기억에서 꺼내 보는 연습", citations: [], origin: .unquoted),
  provenance: .init(origin: .userAuthored))
let operationID = UUID() // 호스트는 저장 시작 전에 폼과 이 ID를 보존합니다.
let plan = try await session.prepareKnowledgeConcept(concept, operationID: operationID)
// 호스트가 plan의 정확한 내용을 표시하고 사용자의 저장 의도를 확인한 뒤:
let receipt = try await session.executeKnowledgeConcept(plan)
let page = try await session.knowledgeGraphNodes(query: "인출 연습")
```

`knowledgeGraphInventory`·`knowledgeGraphNodes`·`knowledgeGraphNode`는 기록의 존재와 현재 원문 상태를 분리합니다. 외부 인용이 없는 개인 기록도 목록에 남습니다. `documentID`는 근거 전체가 그 자료 범위 안에 있는 기록만 허용하며, `includePersonal: false`는 직접 작성 출처이거나 외부 인용이 없는 기록을 제외합니다. 원문이나 연결을 읽지 못한 상태를 인용 검증 성공으로 표시하지 않습니다. DTO의 stored 인용은 검증된 quotation 응답이 아닙니다. 인용 본문은 기존 `readKnowledgeEvidence`·`previewKnowledgePDF`에서 현재 원문을 다시 검사한 후 엽니다.

목록은 기본 50개·최대 100개이며 `nextCursor`로 이어 읽습니다. cursor는 자료함·검색어·종류·자료 범위·원문/스키마 revision에 결속합니다. 변경 후 거부된 cursor를 다른 scope에 재사용하지 말고 첫 페이지부터 같은 범위를 다시 읽습니다. `complete`·`diagnostics`는 빈 결과와 별도로 확인합니다.

관계 정의는 `readKnowledgeProfile()`로 읽습니다. 정의가 없으면 호스트가 `OntologyProfile.personal`의 저장 계획을 `prepareKnowledgeProfile(_:expectedRevision:operationID:)`로 준비하고 정확한 계획을 검토한 뒤 `executeKnowledgeProfile`로 실행합니다. 기존 사용자 정의는 읽은 프로필에 보존합니다. 프로필과 관계는 별개 파일의 별개 저장이며 하나의 원자 작업으로 표시하지 않습니다. 프로필 응답을 잃으면 같은 `operationID`의 `knowledgeProfileOperationStatus`를 조회합니다.

binary 관계는 기존 Assertion의 `form`을 사용합니다. 양쪽 concept endpoint ID를 `conceptIDs`에도 포함하고 사용자가 관계의 방향·뜻·대상을 검토한 상태를 보존합니다.

```swift
import FolioOntology

let subject = RecordReference(kind: .concept, recordID: firstConceptID)
let target = RecordReference(kind: .concept, recordID: secondConceptID)
let assertion = FolioKnowledgeAssertion(id: UUID().uuidString.lowercased(),
  statement: .init(text: "이 개념을 두 번째 개념의 하위 개념으로 정리한다.", citations: [], origin: .unquoted),
  polarity: .affirmed, conceptIDs: [firstConceptID, secondConceptID], evidence: [],
  form: .binary(subject: subject, predicateID: "urn:folio:predicate:broader", object: .node(target)),
  provenance: .init(origin: .userAuthored))
let review = try await session.knowledgeGraphReview(for: assertion)
// 호스트는 해당 revision의 두 대상과 predicate의 뜻을 표시하고 검토를 받습니다.
let plan = try await session.prepareKnowledgeAssertion(assertion, graphReview: review, operationID: UUID())
// 정확한 계획에 대한 저장 의도를 확인한 뒤 executeKnowledgeAssertion(plan)을 호출합니다.
```

대상·정의가 검토 뒤 바뀌면 prepare/execute는 거부하며 새 내용으로 조용히 치환하지 않습니다. 모델 출처는 사용자 편집 뒤에도 유지하고, `modelProposal`에는 provider·입력 digest가 필요합니다. 지식 저장의 불확실한 결과는 기존 concept/assertion operation 조회로 확인하며 자동 재실행하지 않습니다.

`knowledgeGraphNeighborhood`는 깊이 1–2의 주변 관계를, `knowledgeGraphRelations`는 최대 16단계의 고정 계층 계산을, `knowledgeGraphPaths`는 깊이 1–3·최대 3개 증명 경로를 제공합니다. `validateKnowledgeGraph`는 구조 문제를 반환합니다. 직접 기록과 계산 결과, 각 전제의 assertion ID·revision을 구분하며 작업 한도·미완료 상태를 보존합니다. related·supports·challenges·custom 관계는 전이하지 않고, 조건·판본이 있거나 미채택·부정·원문/의미 binding이 오래된 관계는 활성 추론 전제가 아닙니다. 어느 결과도 객관적 진실의 인증이나 원자적 다중 파일 snapshot이 아닙니다.

노드별 조회는 그 대상의 연결 후보를 문서 메타데이터에서 선택하므로 일반 문서나 무관한 노드가 앞쪽 읽기 예산을 소비하지 않습니다. 반환 inventory는 해당 조회의 후보 범위이며 전체 자료함 목록이 아닙니다. 후보 한도를 넘으면 부분 결과를 반환하고 기존 전체 projection을 교체하지 않습니다.

`knowledgeGraphNodes`의 `recordKinds`는 Concept/Assertion을 페이지를 나누기 전에 거릅니다. nodeKinds·recordKinds·query·documentID가 달라지면 이전 cursor를 재사용하지 않습니다.

`exportKnowledgeGraphJSONLD`는 원문을 변경하지 않고 고정 JSON-LD profile의 `Data`를 반환합니다. 주장·조건·출처·직접/계산 구분을 보존하며 무조건적 사실 triple로 평탄화하지 않습니다. 읽지 못한 인용의 본문은 생략하고 `omittedEvidenceIDs`·`complete`·`diagnostics`로 알립니다. 임의 RDF/OWL importer나 전체 표준 적합성을 의미하지 않습니다.

리소스 IRI와 내부 참조는 기존 workspace UUID로 분리합니다. `recordID`·`predicateID` 원문은 유지하며 경로·계정 scope는 노출하지 않습니다. 같은 자료함의 ZIP 복원은 같은 IRI를 유지합니다. 앱과 하위 `WikiWorkspace`의 철회는 기존 내용과 ID를 보존하는 state-only 변경으로 같은 CAS·receipt 경로를 사용하며, 과거 endpoint·원문 현재성을 새로 승인하지 않습니다.

선택형 `FolioSDKUI`의 `FolioKnowledgeView(session:documentID:includePersonal:)`를 호스트 `NavigationStack` 안에 배치할 수 있습니다. 목록·관계·전제·검증한 인용과 JSON-LD 내보내기를 제공하는 읽기 화면입니다. 기존 `FolioLibraryView`의 **내 지식** 버튼도 같은 화면을 엽니다. 편집 폼과 승인·중단 시 보존은 호스트가 위 세션 API로 구성하며 SDK UI가 별도 저장·재시도 경로를 만들지 않습니다.

### 에이전트 도구와 MCP

앱 안 에이전트는 MCP 없이 `FolioSession`을 직접 호출하거나 `knowledgeTools(access:producerID:origin:)`의 공통 명령을 사용합니다. 독립 호스트는 `FolioCommandHost`로 고정 자료함을 엽니다. 두 진입점은 같은 catalogue·writer·복구를 사용합니다. 기본은 읽기 전용이며 `.readWrite`는 호스트가 위임합니다. 출처는 모델 JSON 대신 호스트가 결속합니다. 모델은 `.modelProposal`, 일반 앱 자동화와 CLI는 `.automation`이며 providerID와 실제 입력 digest를 보존합니다.

```swift
let tools = try session.knowledgeTools(access: .readWrite, producerID: "my.app.agent")
let prepared = try await tools.call("folio_prepare",
  argumentsJSON: #"{"action":"concept","name":"회상 연습"}"#)
// prepared.json의 planID와 preview를 호스트 정책에 따라 검토합니다.
// tools.call("folio_execute", argumentsJSON: ...)로 같은 planID만 실행합니다.
```

`tools.descriptors`의 inputSchemaJSON·outputSchemaJSON으로 명령을 발견합니다. CLI와 MCP가 같은 목록을 사용하며 권한 없는 변경 명령은 MCP 목록에서 제외합니다.

| 작업 | 공통 명령 |
| --- | --- |
| 자료함·문서·파일 목록 | `folio_workspace`, `folio_documents`, `folio_document_read`, `folio_library` |
| 비어 있는 고정 목적지의 자료함 준비 | `folio_workspace_create`, `folio_workspace_import` |
| 문서 작성·편집·metadata·근거 기록·OCR 이관 준비 | `folio_source_prepare` |
| 폴더 생성·이동·휴지통·복원·영구 삭제 준비 | `folio_file_prepare` |
| 파일 입력·가져오기·내보내기 | `folio_input`, `folio_import_prepare`, `folio_export`, `folio_artifact_read` |
| 원문·채택 주장 검색과 비교 | `folio_search`, `folio_assertions`, `folio_compare` |
| 근거 주변·PDF 미리보기·표 구조·OCR 대조 | `folio_pdf`, `folio_ocr_review` |
| 지식 기록·관계·경로·profile 검토·색인 | `folio_find`, `folio_read`, `folio_query`, `folio_graph`, `folio_index` |
| 개인 개념·생각·관계·철회 준비와 공통 실행·관측 | `folio_prepare`, `folio_execute`, `folio_operation`, `folio_discard` |

문서 경로는 선택 자료함 안에만 한정합니다. derived 온톨로지 기록은 raw 편집으로 위조·덮어쓰지 못합니다. 원문 인용은 기존 exact reader를 통과하고 private handle에 결속합니다. `folio_query`와 목록의 nextCursor를 끝까지 사용하며 coverageComplete와 이번 페이지의 complete를 구분합니다. 없는 관계를 거짓으로 해석하지 않습니다. PDF 표 구조는 `ocrUnreviewed` 관측입니다.

`folio_query`에 `{"name":"인출 연습"}`을 전달하면 SDK의 `knowledgeContext`를 호출합니다. 뜻이 여러 개면 `choices`에서 고른 `conceptID`를 같은 이름과 함께 보냅니다. 이름 조회는 자료함 전체에 적용되므로 `documentID`와 함께 사용할 수 없습니다. 주장의 조건·값·단위·판본은 각 주장에 포함됩니다. 직접 작성한 항목은 본문을, 인용한 항목은 출처 유형과 근거 ID를 제공합니다. 인용은 `folio_read`에 해당 기록과 `evidenceID`를 전달해 확인합니다. 분류와 추론의 `premiseIDs`는 전제 주장 ID입니다.

`folio_find`·`folio_read`·`folio_query`의 노드 조회·`folio_graph`와 `folio_export(kind: knowledgeJSONLD)`는 선택형 documentID를 받습니다. 지정하면 모든 근거가 그 문서에 속하는 기록만 다루며, 인용 없는 개인 기록이나 선택 밖 문서로 확장하지 않습니다. 결과의 selectedDocumentID와 같은 범위를 다음 페이지에도 유지합니다. 검색 근거의 documentID를 그대로 사용할 수 있습니다. sourceZIP은 전체 원문 백업이므로 문서 필터를 받지 않습니다.

`prepare`는 원문을 쓰지 않습니다. 필요한 profile과 관계는 한 preview에 포함되지만 실행은 별도 source commit입니다. 준비는 기존 계정/자료함 recovery scope의 `ToolPlans`에 보존하며 세션 전환 뒤 이전 도구 객체를 재사용할 수 없습니다. 정확한 prepared edit를 private checkpoint에서 복원할 때도 기존 writer의 workspace·operation·result hash·source CAS 검사는 유지됩니다.

문서 준비의 preview는 객체이며 preview.after가 정확한 저장 예정 본문입니다. 원문·metadata·Markdown import의 순수 준비는 성공한 뒤 보관하므로 이 세 작업의 입력 오류로 미실행 복구 항목을 만들지 않습니다. 저장되지 않은 planID도 오류에 붙이지 않습니다. 기록 작업을 만드는 source-backed/OCR 준비는 복구 checkpoint를 유지합니다. file_prepare의 MCP destructiveHint는 false이며 실제 변경은 folio_execute에서만 일어납니다.

응답 손실·취소·종료 후에는 `folio_operation`에 원래 planID를 전달합니다. `committed`는 receipt 확인, `applied`는 결과 bytes 관측과 receipt 미확인, `uncertain`은 판단 보류입니다. uncertain을 재실행하지 않습니다. exact edit가 없어 `needsPreparation`을 반환할 때만 `folio_prepare`에 retryPlanID를 전달해 예정 recordID를 유지하며 명시적으로 다시 준비합니다. discard는 준비 해제이며 source undo가 아닙니다.

모든 결과는 schemaVersion=1·command·ok·status·scope를 포함하며 본문 한도는 1 MiB입니다. CLI 종료 코드는 정상·부분 조회 0, 잘못된 입력 2, 충돌·needsPreparation·notObserved 3, 권한·접근·사용 중 4, applied·uncertain 5입니다. 잘못된 cursor 형식은 입력 오류, 유효한 cursor의 범위·revision 변경은 충돌입니다. profile과 관계의 두 commit은 하나의 원자적 transaction이라고 표시하지 않습니다.

근거 응답은 extraction·producer와 quotationVerified를 보존합니다. OCR 재인식 후보의 quotationVerified는 false이며, ocrUnreviewed를 검토 완료나 사실 인증으로 승격하지 않습니다. JSON-LD 내보내기는 complete·diagnostics·omittedEvidenceIDs를 함께 반환합니다. export의 임시 사본은 private artifact 복사가 끝나면 제거합니다.

#### Mac CLI와 로컬 MCP

별도 `AgentIntegration` 패키지는 Mac 전용 `FolioCLI`·`FolioMCP`와 iOS/Mac 공통 `FolioMCPBridge`·`FolioMCPConnection`·앱 composition용 `FolioMCPAppUI`를 제공합니다. root SDK·UI는 MCP에 의존하지 않습니다. 사용자가 만든 [swiftMcp 0.4.4](https://github.com/axiom-orient/swiftMcp/tree/0.4.4)를 정확히 고정합니다. 지원 프로필은 **2026-07-28 server/discover·요청별 _meta**이며 initialize 기반 구형 클라이언트의 동작을 보장하지 않습니다.

```sh
swift build --package-path AgentIntegration --product FolioMCP
swift build --package-path AgentIntegration --product FolioCLI
swift build --package-path AgentIntegration --show-bin-path
```

출력된 bin 경로의 `FolioCLI`로 실행합니다. `--help`·`--schema`는 자료함을 열거나 상태 파일을 만들지 않습니다. 입력은 stdin 또는 `--input FILE|-`의 JSON, stdout은 결과 JSON, stderr는 진단입니다.

```sh
FolioCLI --schema
FolioCLI folio_find --workspace /absolute/FolioWorkspace --input query.json
FolioCLI folio_prepare --workspace /absolute/FolioWorkspace --allow-writes --input concept.json
FolioCLI folio_execute --workspace /absolute/FolioWorkspace --allow-writes --input plan.json
FolioCLI folio_import_prepare --workspace /absolute/FolioWorkspace --allow-writes --file /absolute/note.md
FolioCLI folio_export --workspace /absolute/FolioWorkspace --input export.json --output /absolute/new-backup.zip
```

예를 들어 concept.json은 `{"action":"concept","name":"회상 연습"}`, plan.json은 prepare 결과의 `{"planID":"반환한 UUID"}`, export.json은 `{"kind":"sourceZIP"}`입니다. `--file`은 호스트가 선택한 파일을 private snapshot으로 복사하고 fileID를 넣습니다. `--output`은 반환 artifact를 새 목적지에만 복사하며 기존 파일을 보존합니다. SDK 상태 폴더는 자료함과 분리합니다. CLI와 stdio MCP의 namespace는 각각 `com.folio.cli`·`com.folio.mcp`이므로 준비는 만든 호스트에서 실행하고, 저장된 문서·지식 기록은 함께 읽습니다.

위 명령이 출력한 bin 경로의 FolioMCP를 호스트에 한 번 등록합니다. 자료함은 기존 `_workspace.md`가 있는 절대 경로입니다.

```json
{
  "mcpServers": {
    "folio": {
      "command": "/absolute/bin/FolioMCP",
      "args": ["--workspace", "/absolute/FolioWorkspace", "--allow-writes"]
    }
  }
}
```

`--allow-writes`를 빼면 조회 도구만 노출합니다. 기본 상태 폴더는 Application Support의 FolioAgent이며 필요한 호스트만 `--state-directory`를 지정합니다. 기존 iCloud 자료함은 호스트의 `--icloud-container 컨테이너ID`와 실제 Apple 권한·계정이 필요합니다. CLI의 새 자료함 생성·ZIP 복원은 고정 로컬 목적지만 허용하며 ubiquitous 부모 경로도 거부합니다. iCloud 자료함 생성은 기존 앱 흐름을 사용합니다. stdout은 MCP 전용이고 진단은 stderr입니다. 실제 에이전트 클라이언트 설정은 자동으로 수정하지 않습니다. 선택형 Mac SEMI의 문서 capability와 `FolioAgentsCLI`의 스킬/플러그인 관리는 별도 제품 역할입니다.

#### 외부 앱과 Mac에서 iOS 호출

Folio 앱의 **앱 연결**에서 연결을 켜고 **연결 파일 공유**로 신뢰하는 클라이언트에 전달합니다. 읽기 전용이 기본입니다. 쓰기 허용을 바꾸면 키를 새로 만들어 연결 파일을 다시 공유합니다. 자료함·계정이 바뀌면 연결과 쓰기 허용을 끄며, 연결을 다시 켤 때도 읽기 전용으로 시작합니다. 앱 종료 후에는 새로 켭니다. 연결 파일은 비밀키를 포함하므로 비밀번호처럼 취급합니다.

Mac 에이전트 호스트의 command는 위 `FolioMCP`, args는 `["--connect", "/private/Folio-connection.json"]`로 등록합니다. iOS에서 CLI·subprocess를 실행하지 않습니다. 다른 iOS/Mac 앱은 `FolioMCPRemoteTransport(profile:)`를 사용자 SwiftMcp의 `MCPClient`에 주입할 수 있습니다. 앱 내부 에이전트는 이 연결을 거치지 않습니다.

현재 연결 제품은 저장소를 checkout한 뒤 `AgentIntegration` 디렉터리를 로컬 Swift package로 추가해 사용합니다. root URL package의 FolioCore 제품과 구분합니다. 연결만 필요한 앱은 FolioMCPConnection을 선택하고, MCPClient를 사용하는 타깃에는 사용자 swiftMcp의 MCP 제품도 직접 연결합니다.

```swift
import Foundation
import FolioMCPConnection
import MCP

let profile = try JSONDecoder().decode(FolioMCPPairingProfile.self, from: selectedProfileData)
let transport = try FolioMCPRemoteTransport(profile: profile)
let client = try MCPClient(transport: transport, configuration: .init(
  implementation: MCPImplementation(name: "MyApp", version: "1"), capabilities: MCPClientCapabilities()))
let tools = try await client.listTools()
// 작업을 마치거나 접근권을 해제할 때 연결을 닫습니다.
await transport.close()
```

연결은 Network.framework의 TLS 1.2 PSK, ALPN `folio-mcp/1`, Bonjour `_folio-mcp._tcp`를 사용하는 전용 binding입니다. UTF-8 JSON-RPC 줄 단위 framing과 SDK의 ID·요청별 metadata·취소를 보존합니다. 일반 Streamable HTTP endpoint는 제공하지 않습니다. 최대 4 MiB/frame·8 connections, 기본 handshake 10초·idle 60초이며 인증·ALPN 불일치 시 중단합니다. PSK 적용 범위는 [Apple TN3213](https://developer.apple.com/documentation/technotes/tn3213-moving-from-multipeer-connectivity-to-network-framework)을 따릅니다.

iOS의 foreground·보호 데이터·현재 자료함 범위에서만 사용할 수 있습니다. 같은 iPhone에서 다른 앱으로 전환하면 Folio가 중단될 수 있습니다. 잠금·background·자료함/계정 전환에는 gate를 동기 철회하고 요청·원문 접근을 drain합니다. 같은 자료함의 foreground 복귀는 연결만 재개하며 쓰기를 자동 반복하지 않습니다. 앱 연결의 `com.folio.peer` 복구 namespace는 인증키와 분리해 키를 교체해도 기존 plan·receipt를 관측할 수 있습니다.

여러 창이 공유하는 연결에는 App 수준의 scenePhase를 전달합니다. 한 창이 백그라운드가 돼도 다른 창이 활성 상태면 연결을 유지합니다. iOS 잠금 때는 Class C 문서·초안의 기존 보존 정책과 별개로 외부 command gate를 먼저 철회합니다.

외부 입력은 host의 file grant 또는 `folio_input` begin→append→finish로 얻는 fileID입니다. chunk 반복은 클라이언트 호스트가 처리합니다. 업로드된 Markdown은 derived 기록을 위조할 수 없습니다. evidence·OCR review·artifact handle은 원래 source/recovery scope와 revision에 묶이며 재시작 후에도 다시 검증합니다.

### 선택한 구절로 ChatGPT에 묻기

iPhone용 [선택 조립](../AgentIntegration/Sources/FolioReadingIntegration/InstallReading.swift)은 Folio의 현재 자료함에서 원문을 다시 읽고 Runo의 FolioReadingAgent를 호출합니다. 독립 SDK의 의존성은 그대로입니다. Runo 호스트는 이미 로그인한 ChatGPTAccountSession을 같은 읽기 제품에 전달합니다. [계정 소유권과 검증 범위](FOLIO_RUNO_IMPLEMENTATION_PLAN.md)를 참고하세요.

### 질문과 지정한 근거로 주장 초안 만들기

위의 문서 자동 제안과 별도로, 질문을 지정하는 `proposeKnowledgeAssertions`에는 기본 추출기가 없습니다. 호스트가 `WikiKnowledgeAssertionExtractionProvider`를 구현해 `proposeKnowledgeAssertions(_:evidence:conceptIDs:provider:)`에 명시 전달할 때만 후보를 만듭니다. provider가 없으면 설정되지 않았다는 오류를 반환하며 직접 저장 경로는 유지됩니다. 호스트는 선택한 모델과 외부 전송 여부·이용 조건을 결정합니다.

provider에는 현재 읽은 원문 텍스트·근거 ID·표시 위치와 허용한 개념 목록, 응답 schema만 전달합니다. 자료함 URL·파일 도구·writer·승인 도구는 전달하지 않습니다. 입력은 schema를 포함해 64 KiB, 근거는 최대 64개, 출력은 64 KiB 안의 최대 8개 후보로 제한합니다. 출력은 `WikiKnowledgeAssertionProposer.responseSchemaJSON()`을 따르며 허용한 근거·개념 ID만 참조할 수 있습니다. 알 수 없는 필드, 임의 레코드 ID나 채택 상태, 원문과 다른 직접 인용은 거부합니다. 대기 전후에 원문과 개념 revision을 검사하고, 취소된 provider가 실제로 끝나기 전에는 같은 proposer의 실행 자리를 비우지 않습니다.

반환하는 `WikiKnowledgeAssertionProposal`은 host가 만든 읽기 전용 후보이며 상태는 `draft`입니다. 제안 자체는 파일을 쓰지 않습니다. 사용자가 후보를 검토해 저장할 때 proposal을 받는 `prepareKnowledgeAssertion` overload를 호출하고 같은 계획을 실행합니다. 이 경로는 원문·개념을 다시 검사하고 명시 저장으로 채택하며 provider ID, schema·policy 버전, 입력 digest와 proposal ID를 writer 소유 메타데이터에 보존합니다. 새 수동 입력의 `WikiKnowledgeAssertion.decodeInput(_:)`은 이 메타데이터를 위조할 수 없습니다. 이후 명시 수정도 최초 추출 출처를 보존합니다. 후보가 schema 검사를 통과한 것을 생성 모델의 정확도나 사실성 검증 통과로 표시하지 않습니다.

## 선택형 로컬 OCR

SDK 기본 의존 그래프는 OCR 모델을 포함하지 않습니다. 한국어·영어 스캔을 읽는 호스트는 `FolioOCR` 제품을 명시 추가하고 세션 생성 때 선택합니다.

```swift
import FolioCore
import FolioOCR

let configuration = try FolioConfiguration(
  stateDirectory: stateDirectory,
  namespace: "com.example.research",
  pdfOCRProvider: FolioPaddleOCR()
)
```

`WikiWorkspace`와 `WikiWorkspaceAccess`도 같은 `pdfOCRProvider:`를 받습니다. 생략하면 기존 Apple 호환 경로입니다. 공급자는 세션 수명 동안 고정되며 ID에 엔진·모델 바이트·설정을 묶어야 합니다. 잘못된 ID나 수명 중 ID 변경은 원문/모델 작업 전에 거부합니다. 임의의 공급자는 신뢰할 수 있는 호스트 코드이며 Folio가 그 모델의 정확도를 인증하지 않습니다.

`FolioPaddleOCR`는 고정 PP-OCRv5 한국어 모델과 사전, MNN CPU 한 스레드 실행을 사용합니다. 필요할 때만 모델을 읽고 검출·인식 세션을 순서대로 해제합니다. Python·런타임 다운로드·서비스·카메라 권한은 필요하지 않습니다. 배포 slice는 Apple Silicon Mac, iOS arm64, iOS Simulator arm64입니다. Intel Mac·x86 Simulator 지원을 주장하지 않습니다.

새 검색 선택이 과거 인용의 reader를 바꾸지 않습니다. 기존 Apple 인용은 기존 정확한 producer로 재검사하고, 새 인용은 그 모델/정책의 고정 producer를 사용합니다. 등록되지 않은 producer와 다른 모델 파일은 거부합니다. 새 OCR로 과거 인용을 자동 재작성하거나 인식 실패를 캐시로 우회하지 않습니다. 문자열·SHA·좌표·ID의 일치와 원문·승인·복구 계약은 같습니다. [선정과 한계](OCR_BACKENDS.md) · [PDF 계약](PDF_EVIDENCE.md)

## 기존 Apple OCR 인용의 명시 이관

`savedAppleOCRCitation(notePath:noteRevision:attachmentPath:pageIndex:evidenceID:)`는 저장된 Apple 인용을 찾아 원문 bytes·소유 노트·scope·기존 descriptor ID·페이지·위치를 검사합니다. `origin.preview`는 **이전에 저장한 위치의 대조 snapshot**이며 Apple OCR 재검사 성공이 아닙니다. 일반 `readKnowledgeEvidence`와 `previewKnowledgePDF`의 옛 reader·정확 대조는 바뀌지 않습니다.

```swift
// session은 새 OCR provider를 명시 연결한 기존 FolioSession입니다.
if let origin = try await session.savedAppleOCRCitation(
  notePath: savedNotePath, noteRevision: savedNoteRevision,
  attachmentPath: pdfPath, pageIndex: pageIndex, evidenceID: oldEvidenceID
) {
  let review = try await session.reviewOCRCitationMigration(origin)
  // review.origin과 review.candidates의 문구 및 실제 위치를 원문에서 대조합니다.
  // review.comparisonPreview(replacementIDs:)는 선택 위치를 보여주는 snapshot입니다.
  let plan = try await session.prepareOCRCitationMigration(
    review, replacementIDs: selectedEvidenceIDs, operationID: operationID
  )
  // 사용자/호스트가 이 정확한 계획을 승인한 뒤에만 실행합니다.
  let receipt = try await session.executeOCRCitationMigration(plan)
}
```

선택은 이 대조에서 얻은 같은 원본·페이지·이미지의 후보 1–8개로 제한합니다. 기존 위치와의 실제 겹침은 대조 후보의 자격이며 문자열/좌표 일치 검사를 완화하는 epsilon이 아닙니다. 새 인용은 자신의 producer로 정확히 재검사합니다. 대조 뒤 PDF·owner·기존 저장 노트·선택 내용이 바뀌면 새 승인 없이 저장하지 못합니다. 준비는 기존 작업 메타데이터를 기록할 수 있으며 원문 노트는 쓰지 않습니다.

새 `ocrMigration` derived record는 기존 descriptor·노트 revision과 승인한 새 descriptor를 보존합니다. 기존 노트·claim·concept·원문 PDF를 자동 수정하지 않고 주장의 값/단위/사실성도 승인하지 않습니다. record는 기존 지식 writer/CAS/영수증을 사용하며, 기존 O2/O3 작업 JSON에는 새 optional payload가 없는 상태로 호환됩니다. 원본 인용은 일반 reader에서 계속 Apple 소유입니다.

`ocrCitationMigrationState(origin)`는 저장한 기록 또는 미확정 작업을 재시작 후에도 찾습니다. `.saved(record,status)`의 `sourceObserved`와 영수증 `operation.state`를 구별하세요. source bytes가 계획과 같아도 영수증이 없으면 `uncertain`으로 남을 수 있습니다. `.pending(status)`에서는 결과만 확인하고 새 이관을 실행하지 않습니다. `ocrCitationMigrationOperationStatus(operationID:)`는 원문이 바뀌어도 기존 commit과 현재 인용의 유효성을 구별합니다. `previewOCRCitationMigration(record)`는 새 인용만 현재 원문에서 다시 검사합니다. [대조·승인·복구 계약](OCR_CITATION_MIGRATION.md)

## 편집·저장·복구

```swift
let document = session.documents[0] // 호스트가 빈 목록을 처리한 뒤 선택
try await session.openDocument(id: document.id)
let editedSource = session.draftText + "\n검토한 근거를 원문에 남깁니다.\n"
try session.updateDraft(editedSource)
let receipt = try await session.save()
// receipt.operationID와 sourceRevision은 원문 저장 결과입니다.
try await session.close()
```

UI는 문서를 열 때 `session.editingTarget`을 캡처하고 `updateDraft(_:target:)`, `save(target:)`, `readCurrentSource(target:)`, `resolvePendingSave(target:)`에 그 값을 사용합니다. 이 값은 세션의 자료함과 문서 선택에 묶입니다. 같은 UUID를 가진 다른 자료함이나 이전 편집기의 늦은 입력 콜백은 현재 초안에 반영되지 않습니다. 인자가 없는 편의 API는 현재 선택에 즉시 명령하는 프로그램 호출용입니다. 선택형 UI도 이 고정 대상과 `editingContextID`를 사용하며 검색 결과가 다른 문맥으로 넘어가지 않게 확인합니다.

일반 SDK 저장은 문서 ID 변경을 거부하고 초안을 유지합니다. 제목 변경은 허용하며 저장된 선택 문서의 제목에도 반영합니다. ID 변경이나 손상된 메타데이터 복구는 별도 호스트 도구의 명시적 작업으로 다룹니다.

초안은 front matter를 포함한 Markdown 원문 전체입니다. `updateDraft`는 원문을 쓰지 않고 전용 복구 파일을 먼저 원자적으로 교체합니다. 이는 갑작스러운 전원 손실까지 보장하는 fsync 기반 내구성 계약은 아닙니다. 체크포인트가 실패하면 오류를 전달하므로 호스트 편집기는 자체 입력을 유지하고 사용자에게 복사·공유 경로를 제공해야 합니다. 실패를 무시하고 이전 SDK 값으로 네이티브 편집기를 되돌리지 않습니다. `FolioLibraryView(session:onUncheckpointedEdit:)`의 콜백이 `true`를 알리면 호스트도 해당 화면과 세션을 유지하고, 입력을 별도로 확보하거나 체크포인트 재시도를 마친 뒤 화면을 제거해야 합니다.

`save`는 편집 기준 revision을 사용하며 원문이 달라졌으면 자동 덮어쓰지 않습니다. 원문 writer는 기존 coordinated I/O와 revision CAS를 사용합니다. SDK의 계정·접근 확인은 파일 조정이 끝난 뒤 실제 CAS·게시 직전에도 실행됩니다. 원문을 쓸 수 없더라도 기존 초안을 다른 자료함으로 옮기거나 삭제하지 않습니다.

저장에는 작업 ID와 예상 결과 해시가 연결됩니다. 저장 결과가 불확실하면 초안과 pending 작업을 보존하고, 호스트는 `resolvePendingSave()`로 그 작업의 상태만 확인합니다. 이 API는 원문 저장을 재실행하지 않습니다. `committed`는 영수증을 확인한 결과, `notObserved`는 관측되지 않은 작업, `uncertain`은 판단 보류입니다. 미확정 결과에서 자동 retry나 초안 삭제를 하지 않습니다. `.uncertain`에서 계속 편집하려면 현재 원문과 초안을 검토하고 `adoptReviewedSource(review, mergedText: ..., resolvingPendingSave: operationID)`를 명시 호출합니다. SDK는 원문·작업 ID를 다시 확인하고, 이전 pending 초안의 전체 내용을 같은 상태 범위의 `ReviewedSaves/<operationID>.json`에 덮어쓰기 없이 보존한 뒤 새 초안을 준비합니다. 이전 writer의 intent는 그대로 두며 원문을 재실행하지 않습니다. 이미 committed인 작업은 이 경로로 버릴 수 없고 먼저 영수증을 확인해야 합니다. 이후 저장도 별도 `save`입니다. 원문 충돌은 호스트가 `readCurrentSource()`로 원문을 읽어 초안과 함께 표시하고 사용자의 검토 결과를 명시적으로 적용합니다.

```swift
let review = try await session.readCurrentSource()
// 호스트가 review.text와 session.draftText를 보여 주고 사용자 선택을 받습니다.
try await session.adoptReviewedSource(review, mergedText: userReviewedMarkdown)
let receipt = try await session.save()
```

`readCurrentSource`는 초안과 기준 revision을 바꾸지 않습니다. `adoptReviewedSource`는 그 세션·문서에서 받은 검토 자료인지 확인하고 현재 원문이 검토한 해시와 같은지 다시 읽어 확인한 뒤 초안 기준을 바꿉니다. 원문 저장은 별도 `save()` 호출이며 그 사이 원문이 또 바뀌면 CAS가 거부합니다. 검토 자료를 다른 자료함·세션에 재사용할 수 없습니다. 자동 병합이나 자동 저장을 실행하는 API가 아닙니다.

`close()`는 초안을 체크포인트하고 원문 접근 세션을 닫습니다. 실행 중인 저장·조회와 겹치면 busy 오류를 받으므로 호스트는 진행 작업 완료를 기다리고 닫기가 끝난 다음 security-scoped URL을 해제합니다. 세션·앱 종료가 저장된 초안을 삭제하는 의미는 아닙니다. 원문이 삭제되거나 색인에서 제외돼도 `recoverableDrafts`로 보존 초안을 열 수 있고 선택형 UI의 복구 목록에서 공유할 수 있습니다.

## iCloud와 권한

로컬 자료함과 기본 예제에는 iCloud·App Group·Photos·근거리 네트워크 권한이 필요 없습니다. iOS 파생 저장소의 기본 파일 보호는 `complete`입니다. 기존 기반 계층의 호스트 Info.plist 키 `KnowledgeDataProtection`에 `after-first-unlock`을 명시한 앱은 첫 잠금 해제 이후 보호를 사용합니다. 이 설정은 호스트 전체 정책이며 세션별 설정은 아닙니다. SDK가 이를 자동 추가하거나 변경하지 않습니다. 외부 폴더를 지원하는 호스트는 문서 선택기, sandbox entitlement와 security-scoped bookmark/URL의 접근 수명을 소유합니다. SDK가 권한을 확대하거나 폴더 선택기를 자동 표시하지 않습니다.

iCloud Documents를 사용하려는 호스트는 자신의 App ID에 iCloud capability와 사용할 컨테이너를 설정하고 서명해야 합니다. 허용된 컨테이너 아래에서 실제 선택한 원문 경로를 전달합니다.

```swift
try await session.openWorkspace(
  at: authorizedCloudSourceURL,
  location: .iCloud(containerIdentifier: "iCloud.com.example.Research")
)
```

SDK는 컨테이너와 경로, 실제 `ubiquityIdentityToken`을 확인합니다. 임의의 계정 문자열이나 UUID를 Apple 계정으로 신뢰하지 않습니다. 토큰은 secure archive로 복원하고 객체 동등성으로 비교하며, 안전한 복원·계정 확인이 실패하면 iCloud 원문 접근을 거부하고 기존 복구 자료를 보존합니다. 이 토큰은 iCloud Documents용이며 CloudKit 계정 인증 API를 대신하지 않습니다.

SDK는 기존 scope 해시와 `drafts-v1.json` 형식을 유지하며, scope 옆의 `scope-v1.json`에 로컬·iCloud 구분과 불투명 계정 UUID를 기록합니다. 계정 레지스트리가 사라지거나 기록된 iCloud 계정이 레지스트리에서 누락되면 새 복구 범위를 만들지 않고 오류를 반환합니다. 레지스트리를 복원하면 기존 scope의 초안을 다시 읽습니다. 로컬로 분류된 초안은 최초 iCloud 계정 등록을 막지 않습니다. 분류 정보가 없는 과거 복구본은 등록된 기존 계정으로 다시 열 수 있지만, 새 계정 UUID를 만들기 전에는 복구본을 먼저 확인해야 합니다. 계정 정보까지 유실된 경우에는 계정을 추정하지 않고 복구본을 보존합니다. 이 경우 레지스트리를 복원하거나, 로컬 자료함이었다면 해당 자료함을 먼저 다시 열어 분류해야 합니다.

호스트는 `FolioSourceAccess`를 설정에 전달해 보호 데이터·security-scoped URL·계정 변경 시 원문 접근을 즉시 철회할 수 있습니다. 생성 자체에는 I/O가 없습니다.

```swift
let access = FolioSourceAccess()
let configuration = try FolioConfiguration(
  stateDirectory: hostStateURL,
  namespace: "com.example.Research.documents",
  sourceAccess: access
)
let session = FolioSession(configuration: configuration)
// 원문 접근을 철회하거나 호스트 권한을 해제하기 전에 동기적으로 호출합니다.
access.revoke()
// 진행 요청의 완료를 기다린 뒤:
try await session.close()
// 이후에만 host-owned security-scoped URL 등의 접근을 해제합니다.
```

`revoke()`는 공유 가능한 gate를 영구 철회합니다. 재개하려면 새 gate와 설정으로 새 세션을 만듭니다. gate를 철회해도 이미 게시된 원문 변경을 되돌릴 수는 없습니다. 원문 변경이 먼저 커밋됐다면 저장 영수증이 그 결과를 나타내고, 별도 사용자 변경으로 취소해야 합니다. 호스트는 계정 변경을 감지하거나 보호 데이터·파일 접근 전환을 시작할 때 gate를 철회하고, 비동기 `close()` 완료를 기다린 뒤 접근 권한을 해제합니다. 이미 진행 중인 요청에는 최종 coordinated writer의 gate 확인이 적용됩니다.

호스트는 scene lifetime과 UI에서 진행 중인 요청도 소유합니다. 기본 SDK는 App Group, Spotlight 색인, Keychain 항목, Bonjour·Photos 설정을 자동 등록하지 않습니다. SDK에 iCloud 기능을 가져오는 것만으로 호스트 앱의 entitlement가 생기지는 않습니다.

## 의미 있는 예제와 확인 범위

[연구 자료함 예제 앱](../Examples/FolioSDKHost/README.md)은 한국어 연구 기록·SDK 책임 분담·문서 검토 지침을 Markdown 리소스로 포함합니다. 사용자가 자료함 만들기를 선택하면 새 UUID 폴더로 복사하고, 원문과 SDK 상태를 서로 다른 디렉터리에 둡니다. 기존 Folio 앱 자료함과 초안을 읽거나 초기화하지 않습니다. Mac 실행 파일과 iPhone·iPad 앱은 같은 화면·리소스를 사용합니다. Mac 예제는 보관 실패 콜백을 정상 창 닫기·앱 종료에 연결해 메모리에만 남은 입력이 있으면 종료를 취소합니다. 이 AppKit 연결은 SDK 밖의 예제 타깃에만 있으며 OS 강제 종료 보호를 보장하지 않습니다.

최소 확인은 독립 소비 앱의 빌드, 원문 변경 시 저장 거부와 초안 복구, 같은 UUID의 다른 호스트·위치 구분, 중복 세션 거부처럼 이 분리가 바꾼 경계에 한정합니다. 기존 실기기 결과나 mock 계정 결과는 SDK의 실제 Apple 계정 전환 통과로 대체하지 않습니다.

## 설계 근거

- [SwiftPM dependency 문서](https://docs.swift.org/swiftpm/documentation/packagemanagerdocs/addingdependencies/): 원격 의존성은 URL과 버전 요구사항으로 재현하며 local dependency와 구분합니다.
- [Apple Swift package 리소스 문서](https://developer.apple.com/documentation/xcode/bundling-resources-with-a-swift-package): 예제 리소스는 `Bundle.module`로 접근합니다.
- [Apple iCloud capability 설정](https://developer.apple.com/documentation/xcode/configuring-icloud-services/): 호스트 타깃이 iCloud entitlement·컨테이너·서명을 설정합니다.
- [Apple ubiquityIdentityToken 문서](https://developer.apple.com/documentation/foundation/filemanager/ubiquityidentitytoken): 토큰은 opaque 객체이고 archive byte 해시 대신 객체 동등성으로 계정 변화를 확인합니다.
