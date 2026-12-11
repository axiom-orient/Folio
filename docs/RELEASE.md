# Folio v0.6.1 소스 릴리스

개인 자료의 개념·관계 제안, 채택한 지식 지도, 원본 보관과 PDF 표 검토를 포함하는 소스 릴리스다. 앱·확장 버전은 **0.6.1(9)**, MCP 구현 버전은 **0.6.1**이다. MCP 프로토콜 버전은 기존 **2026-07-28**을 유지한다. [사용법](../README.md) · [SDK·CLI·MCP 계약](SWIFTPM_SDK.md)

## 배포 파일과 빌드

[GitHub Releases · v0.6.1](https://github.com/axiom-orient/Folio/releases/tag/v0.6.1)에서 다음 두 파일을 받는다.

- **Folio-0.6.1-source.bundle**: 태그·Git 이력·소스·라이선스·LFS 포인터를 포함한 Git bundle. 검색/OCR 모델과 네이티브 런타임의 실제 바이트는 포함하지 않는다.
- **Folio-0.6.1-SHA256SUMS.txt**: bundle의 SHA-256.

Git bundle은 Git으로 clone할 수 있는 저장소 패키지다. 대용량 자산은 이미 보관한 Git LFS에서 처음 한 번 준비한다. 설치 앱·DMG·IPA·Developer ID 공증·TestFlight·App Store 배포는 제공하지 않는다.

GitHub에서 직접 받는 방법은 다음과 같다. Git, Git LFS, Python 3, Xcode가 필요하다.

```sh
GIT_LFS_SKIP_SMUDGE=1 git clone --branch v0.6.1 https://github.com/axiom-orient/Folio.git
cd Folio
python3 script/git_storage.py setup
python3 script/git_storage.py prepare
export DEVELOPER_DIR=/Applications/Xcode.app/Contents/Developer
./script/build_and_run.sh --build-only
./script/build_ios.sh --local-simulator
```

첨부 bundle에서 시작하려면 clone 단계 대신 다음을 사용한다. 이후 위의 setup·prepare·빌드 명령을 실행한다.

```sh
shasum -a 256 -c Folio-0.6.1-SHA256SUMS.txt
GIT_LFS_SKIP_SMUDGE=1 git clone --branch v0.6.1 Folio-0.6.1-source.bundle Folio
cd Folio
git remote set-url origin https://github.com/axiom-orient/Folio.git
git fetch origin main
```

macOS 27 / iOS·iPadOS 27 이상을 대상으로 하며 Apple Silicon Mac·iOS arm64·Simulator arm64를 지원한다. Mac 기본 빌드는 로컬 개발 앱을 만들고, iOS 명령은 임시 서명한 Simulator 앱을 만든다. 정식 서명·iCloud·App Group·확장은 호스트 개발팀 설정이 필요하다. [Mac 구성](../MacApp/README.md) · [iOS 구성](IOS_IMPLEMENTATION.md)

Mac CLI·MCP는 `AgentIntegration`의 `FolioCLI`·`FolioMCP` 제품을 빌드한다. [swiftMcp 0.4.4](https://github.com/axiom-orient/swiftMcp/tree/0.4.4)를 사용한다. 외부 AI 호스트별 자연어 수행은 별도 인증하지 않았다.

## v0.6.0 이후 변경

- 가져온 PDF와 노트의 원본을 보관하고, 개념·관계 후보를 검토한 뒤 명시적으로 채택하는 흐름을 추가했다. 자동 분석 옵션과 기기 내 모델의 사용 가능 상태를 구분한다.
- 채택한 직접 관계를 개인 지식 지도에서 탐색하고 주장·원문으로 돌아가는 경로를 추가했다. 모델 후보나 계산 관계를 직접 채택한 사실로 표시하지 않는다.
- PDF 표의 영역·셀·인용 대조와 원문 미리보기를 추가했다. 읽기 결과가 일치하지 않는 셀을 확인된 인용으로 취급하지 않는다. 한국어 스캔·표·수식의 정확도를 보장하지 않는다.
- JSON-LD의 컨텍스트 버전을 정확한 숫자 `1.1`로 내보내 독립 RDF 엔진의 호환 문제를 수정했다.
- OCR CTC 디코더의 UTF-8 경계와 관찰 영역 처리를 보강했다.
- 원격 확인 후 LFS 캐시 사본을 정리하고, 5 MiB를 넘는 새 일반 Git blob을 커밋 전에 차단한다. 모델을 매 릴리스 압축파일에 중복 첨부하는 방식을 중단했다.

기존 인용·claim·producer·좌표를 자동 교체하지 않는다. 업데이트 전 원문과 기기별 복구 상태의 사본을 보관한다. 원문 ZIP은 초안·작업 기록 전체의 백업이 아니다. 미확정 저장은 같은 operation의 결과를 관측하며 자동 재실행하지 않는다. accepted는 사용자의 채택이다. [저장·복구 계약](SWIFTPM_SDK.md) · [제안·지도 계약](PERSONAL_KNOWLEDGE_SUGGESTIONS_PLAN.md) · [PDF/OCR 범위](PDF_EVIDENCE.md)

## GitHub 용량 정책

이전 v0.1.0–v0.6.0의 모델 포함 소스 압축파일은 SHA-256을 대조한 로컬 백업 후 GitHub 첨부에서 제거한다. 기존 태그·커밋·릴리스 기록과 공용 LFS 자산은 유지한다. 예전 버전은 해당 태그를 clone하고 `git lfs pull`로 준비한다. 기존 릴리스 본문에도 첨부 정리와 대체 빌드 경로를 안내한다.

v0.6.1부터 태그를 Git bundle로 배포하며 50 MiB를 넘으면 패키지 생성이 실패한다. 모델 원본은 공용 LFS에 한 번 보관한다. 앱 빌드 전 준비 과정이 작업 자산의 SHA-256을 확인하고 원격에 있는 캐시만 회수한다. 이미 준비한 자산으로는 오프라인 빌드가 가능하다. [관리·복구 방법](GIT_STORAGE.md)

## 확인 범위

최종 태그의 소스 bundle은 Git 경로를 허용 목록으로 사용한다. 별도 clone의 커밋·모든 경로·파일 바이트·실행 권한·심볼릭 링크·LFS 포인터를 대조하고 SHA-256을 제공한다. 개인 자료·원시 검증 기록·자격 증명·빌드 캐시는 배포물에 포함하지 않는다.

Xcode 27.2(27B52), Apple Swift 6.4.2에서 다음을 확인했다.

- Root SwiftPM 448개를 실행했다. 일반 UI·코어·가져오기·개발 도구 검사는 통과했고, 최초 메모리 압박으로 실패한 모델 검사는 단독 재실행으로 통과했다. 관련 지식 26개·개발 도구 15개를 재실행했으며, 대용량 그래프 검사는 별도로 전체 assertion을 통과했다.
- 2,001개 파일을 여러 번 읽는 그래프 검사와 약 4 MiB JSON을 왕복하는 TLS 검사의 실행 제한을 작은 메모리의 debug 환경에 맞췄다. 제품의 시간 제한·검증 assertion·인증 거부 검사는 유지한다. 그래프 단독 검사는 약 35초에 통과했다.
- CLI/MCP 7개, Git 용량 관리 10개, 실제 CTC 디코더의 합성 계약 4개 그룹을 통과했다. 외부 scratch 경로의 실행파일을 테스트에서 명시할 수 있도록 수정했다.
- 같은 제품 JSON-LD를 RDFLib 7.6.0·PyOxigraph 0.5.14로 읽고 222개 RDF 트리플과 기대 관계 3개·전제 참조를 확인했다.
- Mac SwiftPM 앱 빌드와 arm64 iOS Simulator 앱 빌드를 통과했다. iOS 앱·Spotlight 확장의 0.6.1(9) metadata와 임시 서명 무결성을 확인했다.
- 공용 LFS의 OCR 자산을 인증 정보 없이 실제 다운로드하고 SHA-256을 대조했다. 릴리스 bundle도 재-clone하여 모든 파일 바이트·권한·링크를 검사한다.

최초 실행과 개별 재검사의 로그는 로컬 배포 검증 기록에 함께 보관한다. 실제 iPhone/iPad·iCloud 다중 기기/계정 전환·모든 화면과 VoiceOver·장시간 성능·전력·외부 AI 호스트의 자연어 수행은 이번 소스 배포에서 인증하지 않는다. 모델 정확도나 전체 OWL/SHACL 추론 엔진 인증을 뜻하지 않는다.

Folio는 [MIT](../LICENSE)이며 타사 소스·모델·런타임은 각각의 고지를 따른다. [Vendor](../Vendor/README.md) · [OCR 라이선스](../Vendor/PaddleOCR/Licenses)
