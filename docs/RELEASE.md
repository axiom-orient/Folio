# Folio v0.6.0 소스 릴리스

개인 개념·분류·개별 대상·생각을 관계로 연결하고 다시 사용하는 모바일 온톨로지다. Mac·iPhone·iPad 앱, Swift SDK, Mac CLI와 외부 MCP 연결을 포함한다. 앱·확장 metadata는 **0.6.0(8)**, MCP 구현 버전은 **0.6.0**, 프로토콜 버전은 **2026-07-28**이다. [사용법](../README.md) · [SDK·CLI·MCP 계약](SWIFTPM_SDK.md)

## 배포 파일

[GitHub Releases · v0.6.0](https://github.com/axiom-orient/Folio/releases/tag/v0.6.0)의 두 첨부 파일을 같은 폴더에 받는다.

- **Folio-0.6.0-source.tar.gz**: 태그의 공개 소스, 실제 검색/OCR 모델·토크나이저, arm64 OCR 런타임과 라이선스.
- **Folio-0.6.0-SHA256SUMS.txt**: 첨부 아카이브의 SHA-256.

```sh
shasum -a 256 -c Folio-0.6.0-SHA256SUMS.txt
tar -xzf Folio-0.6.0-source.tar.gz
cd Folio-0.6.0
```

첨부 아카이브는 LFS 파일의 실제 bytes를 포함한다. GitHub 자동 Source code의 LFS 포인터와 구별한다. 설치 앱·DMG·IPA는 제공하지 않는다. Developer ID 서명·공증·TestFlight·App Store 배포가 아니다.

## v0.5.2 이후 변경

- 외부 인용 없이 개인 개념·분류·개별 대상·생각을 작성한다. 이름·별칭과 stable ID를 분리하고 작성 출처를 보존한다.
- 상위 개념·상위 분류·사례·연관·지지·문제 제기·사용자 관계를 기록한다. 직접 기록과 고정 규칙으로 계산한 연결·전제를 구분한다. 후보 profile·대상 종류·현재 revision·계층 순환을 저장 전에 검사한다.
- Swift SDK·선택형 SDK UI에 지식 조회·관계·경로·구조 검사·철회·JSON-LD 내보내기를 연결한다. 기존 v1 인용·조건·값·단위·판본과 strict reader를 유지한다.
- Mac CLI·MCP는 동일 26개 제품 명령과 prepare/execute/operation·receipt를 사용한다. 문서·파일·가져오기·내보내기·검색·비교·PDF/OCR·온톨로지를 포함하며 문서 범위를 지정할 수 있다.
- 앱 내부 에이전트는 SDK를 직접 호출한다. 외부 앱·Mac은 사용자가 켠 앱 연결을 통해 TLS-PSK로 호출한다. 읽기 전용이 기본이며 iOS에는 CLI를 넣지 않는다.
- 원문 준비 오류의 불필요한 복구 항목, paging 뒤 필터링, MCP preview 형식 불일치, 중복 export 임시 사본을 정리했다. Mac 개발 번들에도 로컬 네트워크·Bonjour 설명을 보존한다.

원격 최신 v0.5.2의 checkpoint 중복 쓰기 제거·출력 전용 manifest·provider 종료 관측 수정을 포함한다. 최신 공개 수정 위에 이번 구현을 결합했으며 기존 릴리스를 덮어쓰지 않는다.

## 빌드와 사용

Xcode 27.2, macOS 27 / iOS·iPadOS 27 이상, Apple Silicon Mac·iOS arm64·Simulator arm64를 대상으로 한다. Git으로 받으면 v0.6.0에서 git lfs pull을 먼저 실행한다. 첨부 아카이브는 이 단계가 필요 없다.

```sh
export DEVELOPER_DIR=/Applications/Xcode.app/Contents/Developer
./script/build_and_run.sh --build-only
./script/build_ios.sh --local-simulator
swift build --package-path AgentIntegration --product FolioCLI
swift build --package-path AgentIntegration --product FolioMCP
```

Mac 기본 명령은 로컬 개발 번들을 만들고 실행하지 않는다. iOS 명령은 임시 서명한 Simulator 앱을 만들며 설치·실행하지 않는다. iCloud·App Group·확장은 Folio.xcodeproj의 호스트 개발팀 설정이 필요하다. [Mac 구성](../MacApp/README.md) · [iOS 구성](IOS_IMPLEMENTATION.md)

root SwiftPM 소비자는 FolioCore·선택형 FolioSDKUI를 사용한다. MCP 제품은 checkout한 저장소의 AgentIntegration 로컬 패키지에서 선택한다. 사용자 [swiftMcp 0.4.4](https://github.com/axiom-orient/swiftMcp/tree/0.4.4)를 고정하며 구형 initialize 클라이언트 호환을 보장하지 않는다. 외부 AI 호스트별 호환은 별도 미인증이다.

## 검토와 확인 범위

소스 릴리스 기준으로 판단한다. 온톨로지·기존 writer·복구·CLI·MCP·실제 TLS 경계의 선별 실행과 iOS Simulator·Mac 빌드 근거는 [구현계획 25–28절](ONTOLOGY_IMPLEMENTATION_PLAN.md)에 기록했다. 최종 코드 검토의 고유 검사 10개는 앱 사전검증·출처·접근 철회, 원문·파일·import/export·paging·문서 범위, 실제 CLI/MCP를 포함한다.

이번 배포에서는 새로 바뀐 Mac 번들 metadata와 v0.5.2 checkpoint 경계의 기존 검사 두 개만 실행했다. 기본 MacApp SwiftPM 경로의 실제 개발 번들 생성, 0.6.0(8)·네트워크 설명·Bonjour 항목·로컬 임시 서명 무결성을 확인했다. 기존 제품 테스트·실기기·전체 suite는 반복하지 않았다.

배포 아카이브는 태그의 Git 경로를 허용 목록으로 사용한다. 재해제 후 경로·내용·파일 권한·심볼릭 링크와 실제 LFS bytes를 대조하고 SHA-256을 제공한다. 개인 자료·조사/원시 실행 기록·자격 증명·Git 데이터·빌드 캐시는 공개 아카이브에 넣지 않는다.

실제 iPhone/iPad·iCloud 다중 기기/계정 전환·모든 화면/VoiceOver·대용량/장시간·전력·외부 AI 호스트의 자연어 수행은 이번에 인증하지 않았다. 전체 OWL/SHACL 추론 엔진이나 OCR·수식 정답 인증을 제공한다는 뜻도 아니다.

## 연결·원문·복구

iOS MCP는 foreground·보호 데이터·현재 자료함 범위에서 동작한다. 같은 iPhone에서 다른 앱으로 전환하면 중단될 수 있다. 잠금·background·자료함/계정 전환에는 외부 gate를 철회하고 작업을 drain한다. 연결 파일은 비밀키를 포함한다. 연결을 끄거나 권한을 바꾸면 기존 키를 폐기하며 앱 재시작 때 자동으로 연결하지 않는다.

업데이트가 사용자 자료함을 자동 이관·재작성하지 않는다. 새 개인 지식은 version 2 기록을 사용하며 기존 인용·claim·producer·좌표를 자동 교체하지 않는다. 이전 앱이 새 기록을 정상 처리한다고 가정하지 않는다. 이전 버전으로 돌아가려면 업그레이드 전 원문과 기기별 복구 상태의 사본을 보존한다. 원문 ZIP은 초안·작업 기록 전체의 백업이 아니다.

미확정 저장은 같은 operation의 결과를 관측하며 자동 재실행하지 않는다. accepted는 사용자 채택이며 객관적 진실이나 OCR 검토 완료가 아니다. 기존 Apple 인용은 원래 reader를 유지하고, 새 인용은 명시 승인한 이관 기록으로 보관한다. [복구 계약](SWIFTPM_SDK.md) · [PDF/OCR 범위](PDF_EVIDENCE.md) · [인용 이관](OCR_CITATION_MIGRATION.md)

Folio는 [MIT](../LICENSE)다. 타사 소스·모델·런타임은 각각의 고지를 따른다. [Vendor](../Vendor/README.md) · [OCR 라이선스](../Vendor/PaddleOCR/Licenses)
