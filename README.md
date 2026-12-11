# Folio

Mac·iPhone·iPad에서 자료와 자신의 생각을 개념·주장·관계로 연결하고, 필요한 맥락과 원문 근거를 다시 사용하는 개인 온톨로지입니다.

v0.6.1은 자료 없는 개인 작성, 분류·관계 탐색, Mac CLI와 외부 앱 연결을 제공합니다. 앱 안 에이전트는 SDK를 직접 호출하고, 외부 앱·Mac은 같은 기능을 MCP로 사용합니다. iOS에는 CLI를 넣지 않습니다. [구현 범위·실행 근거](docs/ONTOLOGY_IMPLEMENTATION_PLAN.md) · [CLI·앱 연결](docs/SWIFTPM_SDK.md#에이전트-도구와-mcp)

## 사용

**지식**에서 내 개념·생각을 만들고, 상세의 **연결**에서 관계를 저장합니다. 직접 기록과 계산된 연결·전제, 원문 근거를 구분해서 읽습니다. 자료를 읽는 흐름은 다음과 같습니다.

1. **자료 추가**에서 PDF·Markdown을 가져오거나 노트를 만듭니다.
2. **자료에서 검색**을 열고 찾을 내용을 입력합니다. 원문 인용과 일치하는 저장 주장을 함께 읽습니다. 키워드가 기본이며 **검색 옵션 → 뜻으로 찾기**에서 기기 내 한국어·영어 의미 검색을 선택할 수 있습니다.
3. 인용의 출처를 눌러 원문 페이지·영역·행을 확인하고 **이 인용을 노트로 저장**으로 바로 보관합니다. 저장 노트의 출처를 누르면 같은 원문 위치를 다시 엽니다. **용어 연결**·**주장 저장**은 인용의 더 보기에서 실행합니다.

문서 옵션의 **개념·관계 제안**을 열면 기기 내 모델이 선택한 PDF 또는 노트에서 후보를 찾습니다. 인용을 열어 위치를 확인한 뒤 기존 개념에 연결하거나 새 개념으로 저장합니다. 두 개념을 확인한 관계는 따로 채택할 수 있습니다. 자료함별 자동 분석 옵션은 저장·가져오기가 끝난 자료에 적용됩니다. **지식 → 개인 지식 지도**에서 채택한 관계를 누르면 주장과 원문을 다시 열 수 있습니다. [제안·지도 계약](docs/PERSONAL_KNOWLEDGE_SUGGESTIONS_PLAN.md)

텍스트·스캔 PDF와 본문에 이미지 표·수식이 섞인 PDF를 지원합니다. 읽지 못한 페이지와 OCR의 한계도 표시합니다. 개념·주장에는 다른 이름, 조건·값·단위·판본을 연결할 수 있습니다. 원문 일치와 사용자의 채택을 객관적 진실의 인증으로 표시하지 않습니다. [PDF·OCR 지원 범위](docs/PDF_EVIDENCE.md) · [현재 구현과 후속 범위](docs/ONTOLOGY_IMPLEMENTATION_PLAN.md)

## 원문·승인·복구

자료함의 Markdown·PDF가 원문입니다. 검색 색인은 다시 만들 수 있고, 검색 결과나 모델 후보를 원문에 자동 반영하지 않습니다. 저장할 때 원문 버전을 검사하며, 변경된 개념 연결은 현재 내용을 다시 검토합니다. 초안과 불확실한 저장의 작업 기록을 유지하고 같은 작업의 결과를 확인합니다. 자료함 ZIP과 기기 내 초안·작업 기록의 보존 범위는 다릅니다. [저장·복구 계약](docs/SWIFTPM_SDK.md) · [문서 관리](docs/DOCUMENT_MANAGEMENT.md)

기존 Apple OCR 인용은 원문과 저장 위치를 대조한 뒤 새 인용을 승인해 이관할 수 있습니다. 이전 저장 결과를 확인한 뒤 새 대조를 자동 준비합니다. 기존 PDF·노트·인용은 보존합니다. [인용 이관](docs/OCR_CITATION_MIGRATION.md)

## 소스 배포와 빌드

[GitHub Releases · v0.6.1](https://github.com/axiom-orient/Folio/releases/tag/v0.6.1)에서 **Folio-0.6.1-source.bundle**와 **Folio-0.6.1-SHA256SUMS.txt**를 받습니다. 소스 bundle에는 Git 이력과 LFS 포인터를 담고, 검색/OCR 모델·토크나이저와 OCR 네이티브 런타임은 첫 빌드 전에 LFS에서 받습니다. 설치용 앱·DMG·IPA는 제공하지 않습니다. [배포 범위·체크섬·검증](docs/RELEASE.md) · [화면과 사용 흐름](docs/FOLIO_REDESIGN.md)

Xcode 27.2에서 확인했으며 macOS 27 / iOS·iPadOS 27 이상을 대상으로 합니다. 앱과 선택형 OCR 런타임은 Apple Silicon Mac·iOS arm64·Simulator arm64를 제공합니다. Git으로 받으면 Git LFS를 설치한 뒤 모델을 내려받습니다.

```sh
GIT_LFS_SKIP_SMUDGE=1 git clone --branch v0.6.1 https://github.com/axiom-orient/Folio.git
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

호스트 앱은 `FolioCore`와 선택형 `FolioSDKUI`를 사용합니다. 로컬 CPU OCR은 `FolioOCR`를 명시 추가합니다. 기존 앱의 호환 제품과 선택형 Mac SEMI 연결도 유지합니다. [SDK 계약](docs/SWIFTPM_SDK.md) · [통합 예제](Examples/FolioSDKHost/README.md) · [플랫폼 경계](docs/PLATFORM_DECISIONS.md)

Folio는 [MIT 라이선스](LICENSE)를 따릅니다. 타사 소스·모델의 출처와 라이선스는 [Vendor 고지](Vendor/README.md)와 [의미 검색 문서](docs/SEMANTIC_SEARCH_IMPLEMENTATION.md)에 있습니다. 개인 자료, 원시 검증 기록과 날짜별 조사 이력은 공개 배포에서 제외합니다.
