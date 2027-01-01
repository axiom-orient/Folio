# Folio

Folio는 Mac·iPhone·iPad에서 쓰는 개인 온톨로지 라이브러리와 앱입니다. 개념 이름이나 별칭으로 **내가 정한 뜻, 기록한 주장, 원문 근거, 추론의 전제**를 함께 읽습니다.

[개인 지식 서비스 방향](docs/FOLIO_PERSONAL_KNOWLEDGE_SERVICE_DIRECTION.md) · [Runo 통합과 검증 범위](docs/FOLIO_RUNO_IMPLEMENTATION_PLAN.md)

두 저장소를 나란히 둔 iOS 개발 빌드에서는 **검색 또는 질문 → 근거로 묻기**로 구절을 골라 설명을 요청할 수 있습니다. Runo는 자료가 있으면 질문창의 책 버튼을 기본으로 켭니다. Folio가 기기에서 먼저 검색합니다. 입력창 위에 원문 일부가 보이면 화살표로 질문과 해당 구절을 보냅니다. Runo 설정에서 선택한 모델을 사용합니다. 별도로 설치한 앱 사이에는 자료나 로그인을 자동으로 복사하지 않습니다. iPhone에서 기존 Runo 연결로 [구독 응답과 직접 인용을 확인했습니다](docs/FOLIO_RUNO_IMPLEMENTATION_PLAN.md#일반-입력창-검증). 기본 SDK에는 Runo 의존성이 없습니다.

## 라이브러리

독립 온톨로지 코어, SDK, 앱의 최소 버전은 iOS·iPadOS 17입니다. SDK와 앱은 지식 작성, 조회, 추론, 모순 확인과 일반 OCR을 지원합니다. PDF 표·구조 인식은 26 이상, Apple 기기 내 자동 추출은 26.4 이상에서 Apple Intelligence를 사용할 수 있을 때 동작합니다.

| 필요한 기능 | 사용할 제품 |
| --- | --- |
| 개념·분류·사례, 관계 정의, 모순 판별, 전제가 있는 추론 | [`FolioOntology`](Ontology/Package.swift) |
| 개인 자료함, 근거·판본 관리, 자동 추출과 검토, 지식 조회 | [`FolioCore`](Sources/FolioCore/FolioSession.swift) |

문서 관리 앱은 ASK의 문서 엔진과 열린 FolioSession을 사용합니다. 원본·판본과 지식 노트는 Folio가 보관합니다. 외부 도구는 [Folio MCP](AgentIntegration/Package.swift)를 사용합니다. [Runo 문서 검색](docs/FOLIO_RUNO_IMPLEMENTATION_PLAN.md#별도-ask-문서-엔진)은 앱이 허용한 범위에서만 실행합니다.

온톨로지만 쓰려면 체크아웃의 `Ontology/`를 Swift 패키지로 열면 됩니다. 외부 패키지나 모델 파일 없이 `swift test --package-path Ontology`로 실행할 수 있습니다. 루트 패키지에서도 같은 소스로 `FolioOntology` 제품을 제공합니다.

`FolioCore`로 자료함을 열면 직접 쓴 생각과 채택한 지식을 이름으로 조회할 수 있습니다.

```swift
let context = try await session.knowledgeContext("인출 연습")
if let concept = context.concept {
  print(concept.definition?.text ?? "")
  for claim in context.claims { print(claim.statement.text) }
  for member in context.classification { print(member.subject.labels) }
  for inference in context.inferences { print(inference.object.labels, inference.premises) }
}
```

같은 조건의 관계에 긍정과 부정이 함께 있으면 `conflicts`에 양쪽을 남기고 추론에서 제외합니다. 같은 이름이 여러 뜻이면 `choices`에서 고른 ID를 `conceptID`로 전달합니다. `complete`가 거짓이면 `diagnostics`에서 조회 범위를 확인합니다.

[설계 원칙](AGENTS.md) · [개인 온톨로지](docs/KNOWLEDGE_PLATFORM_IMPLEMENTATION.md) · [SDK 사용법](docs/SWIFTPM_SDK.md) · [CLI와 MCP](docs/SWIFTPM_SDK.md#에이전트-도구와-mcp)

## 앱

1. **지식**에서 개념과 내 생각을 작성합니다. 상세의 **연결**에서 관계를 저장합니다.
2. **자료 추가**에서 PDF·Markdown을 가져오거나 노트를 만듭니다. **지식 → 더 보기 → 자료함 지식 제안**에서 미완료 자료를 분석합니다. 원문을 확인하고 기존 개념에 연결하거나 새 개념을 만듭니다. 주장과 관계는 각각 채택합니다.
3. **자료에서 검색** 또는 **검색 또는 질문**으로 저장한 주장과 원문을 찾습니다. 인용을 누르면 페이지·영역·행을 확인할 수 있습니다. 뜻 검색은 검색 옵션에서 선택합니다. 채택한 관계만 둘러보려면 **지식 → 더 보기 → 개인 지식 지도**를 엽니다.

## 원문·승인·복구

자료함의 Markdown·PDF가 원문입니다. 검색 색인은 다시 만들 수 있고, 검색 결과나 모델 후보를 원문에 자동 반영하지 않습니다. 저장할 때 원문 버전을 검사하며, 변경된 개념 연결은 현재 내용을 다시 검토합니다. 초안과 불확실한 저장의 작업 기록을 유지하고 같은 작업의 결과를 확인합니다. 자료함 ZIP과 기기 내 초안·작업 기록의 보존 범위는 다릅니다. [저장·복구 계약](docs/SWIFTPM_SDK.md) · [문서 관리](docs/DOCUMENT_MANAGEMENT.md)

기존 Apple OCR 인용은 원문과 저장 위치를 대조한 뒤 새 인용을 승인해 이관할 수 있습니다. 이전 저장 결과를 확인한 뒤 새 대조를 자동 준비합니다. 기존 PDF·노트·인용은 보존합니다. [인용 이관](docs/OCR_CITATION_MIGRATION.md)

## 소스 배포와 빌드

[GitHub Releases · v0.9.1](https://github.com/axiom-orient/Folio/releases/tag/v0.9.1)에서 **Folio-0.9.1-source.bundle**와 **Folio-0.9.1-SHA256SUMS.txt**를 받습니다. 소스 bundle에는 Git 이력과 LFS 포인터를 담고, 검색/OCR 모델·토크나이저와 OCR 네이티브 런타임은 첫 빌드 전에 LFS에서 받습니다. 설치용 앱·DMG·IPA는 제공하지 않습니다. [배포 범위·체크섬·검증](docs/RELEASE.md) · [화면과 사용 흐름](docs/FOLIO_REDESIGN.md)

Xcode 27.2에서 확인했으며 macOS 27 / iOS·iPadOS 17 이상을 대상으로 합니다. 앱과 선택형 OCR 런타임은 Apple Silicon Mac·iOS arm64·Simulator arm64를 제공합니다. Git으로 받으면 Git LFS를 설치한 뒤 모델을 내려받습니다.

```sh
GIT_LFS_SKIP_SMUDGE=1 git clone --branch v0.9.1 https://github.com/axiom-orient/Folio.git
cd Folio
python3 script/git_storage.py setup
python3 script/git_storage.py prepare
export DEVELOPER_DIR=/Applications/Xcode.app/Contents/Developer
./script/build_and_run.sh --build-only
./script/build_ios.sh --local-simulator
```

Mac 명령은 로컬 자료함 개발 앱을 만듭니다. iOS 명령은 개발팀 계정 없이 임시 서명한 Simulator 앱을 빌드하며 설치·실행하지 않습니다. 정식 서명·iCloud·App Group·확장은 `Folio.xcodeproj`에서 각 개발팀의 capability를 설정합니다. [Mac 개발 구성](MacApp/README.md) · [iOS 설정](docs/IOS_IMPLEMENTATION.md)

`python3 script/git_storage.py setup`을 한 번 실행한 뒤 `python3 script/git_storage.py prepare`로 자산을 준비합니다. Mac·iOS 빌드 스크립트도 준비 단계를 자동 실행합니다. Xcode·`swift test`를 직접 사용할 때는 먼저 준비 명령을 실행합니다. 모델은 작업 폴더에 유지하고 원격에서 확인한 LFS 캐시 사본만 지웁니다. [Git 용량 관리·오프라인 사용](docs/GIT_STORAGE.md)

## SDK와 라이선스

호스트 앱은 `FolioCore`와 선택형 `FolioSDKUI`를 사용합니다. 로컬 CPU OCR은 `FolioOCR`를 명시 추가합니다. Mac의 SEMI 연결은 선택 사항입니다. [SDK 계약](docs/SWIFTPM_SDK.md) · [통합 예제](Examples/FolioSDKHost/README.md) · [플랫폼 경계](docs/PLATFORM_DECISIONS.md)

Folio는 [MIT 라이선스](LICENSE)를 따릅니다. 타사 소스·모델의 출처와 라이선스는 [Vendor 고지](Vendor/README.md)와 [의미 검색 문서](docs/SEMANTIC_SEARCH_IMPLEMENTATION.md)에 있습니다. 개인 자료, 원시 검증 기록과 날짜별 조사 이력은 공개 배포에서 제외합니다.
