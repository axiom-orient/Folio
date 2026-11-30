# Folio v0.5.0 소스 릴리스

**한 번 검색 → 원문 확인 → 명시 저장**을 중심으로 원문 인용과 이미 채택한 주장을 함께 조회한다. 기존 자료 관리·개념/주장·한국어 의미 검색·로컬 CPU OCR·Apple OCR 인용 승인 이관을 포함하며 원문·승인·복구 계약을 유지한다. [사용 흐름](FOLIO_REDESIGN.md) · [SDK 계약](SWIFTPM_SDK.md)

## 배포 파일

[GitHub Releases · v0.5.0](https://github.com/axiom-orient/Folio/releases/tag/v0.5.0)의 첨부 파일을 사용한다.

- **Folio-0.5.0-source.tar.gz**: 태그의 공개 소스, 실제 검색/OCR 모델·토크나이저, arm64 OCR 네이티브 런타임과 라이선스.
- **Folio-0.5.0-SHA256SUMS.txt**: 첨부 소스 아카이브의 SHA-256.

```sh
shasum -a 256 -c Folio-0.5.0-SHA256SUMS.txt
tar -xzf Folio-0.5.0-source.tar.gz
```

GitHub 자동 `Source code`와 모델을 실제로 포함한 첨부 아카이브는 다르다. Git checkout은 `v0.5.0` 태그에서 `git lfs pull`이 필요하다. 설치 `.app`·DMG·IPA와 Apple 배포 서명·공증은 제공하지 않는다. [Git LFS 아카이브 안내](https://docs.github.com/en/repositories/managing-your-repositorys-settings-and-features/managing-git-lfs-objects-in-archives-of-your-repository)

## v0.4.0 이후 변경

- **통합 지식 조회:** SDK와 앱의 `knowledgeLookup`이 같은 reader에서 원문 인용과 현재 근거를 확인한 accepted 주장을 반환한다. 검토한 별칭은 개념 ID로 연결하며 동명이면 선택한다. 다른 자료 범위를 자동으로 포함하지 않는다.
- **명확한 결과:** 저장한 주장·작성한 해석·원문 발췌를 구별하고 각 원문 위치를 직접 연다. 용어·주장을 저장하면 같은 검색 결과가 갱신된다. 하단 저장은 ‘인용 N개’로 대상을 명시한다.
- **구조 정리:** UI의 특정 검색 모델 의존을 앱 진입점으로 옮겼다. 앱과 SDK가 같은 provider 계약을 사용하며 기존 앱은 같은 E5·MiniLM을 명시 연결한다. 공용 주장 표시와 read-only publication 검사로 중복 구현을 피하고 반복 메뉴·sheet 인자를 제거했다.
- **안내·문서 정리:** 저장 오류를 긴 폼 아래에서 상단으로 옮겼다. 미배포 안내를 현재 버전 계약으로 교체하고 이미 배포된 import helper의 오래된 Vendor adaptation checksum을 소스 수정 없이 동기화했다.

주장 조회는 단일 개념 연결 또는 literal 문구 조회다. 임의 자연어 추론·자동 상충 판정·객관적 진실 인증은 제공하지 않는다. 모델 기준·원문 수치/좌표 검사·기존 source-only `knowledgeAnswer` 직렬화·record schema·writer/CAS·영수증/복구 형식은 유지한다. 새 graph DB·저장 엔진·생성 backend·자동 승인·재시도는 추가하지 않았다. [O4·O5 도입 조건](ONTOLOGY_IMPLEMENTATION_PLAN.md)

별도 `FolioUI` 호스트가 `WikiAppModel()`만 생성하던 경우 뜻 검색에는 명시적인 `knowledgeSearchProviders` 전달이 필요하다. 기본 Folio 앱은 이를 이미 구성한다. [호스트 구성](SWIFTPM_SDK.md#제품과-의존-방향)

## 빌드

Xcode27.2, macOS27 / iOS·iPadOS27 이상을 대상으로 한다. 앱과 선택형 OCR의 네이티브 slice는 Apple Silicon Mac·iOS arm64·Simulator arm64다. `FolioCore`·`FolioSDKUI`·`FolioUI`에 검색 모델이 강제되지 않지만 기존 배포 앱의 모델 자산을 제거한 것은 아니다.

```sh
export DEVELOPER_DIR=/Applications/Xcode.app/Contents/Developer
./script/build_and_run.sh --build-only
./script/build_ios.sh --local-simulator
```

Mac 명령은 로컬 개발 번들, iOS 명령은 개발팀 계정 없이 임시 서명한 Simulator 빌드다. 설치·실행·실기기 사용을 요청하지 않는다. iCloud·App Group·확장은 호스트 개발팀이 설정한다. [Mac](../MacApp/README.md) · [iOS](IOS_IMPLEMENTATION.md)

## 검증 범위

통합 조회 구현 단계에서 핵심 Swift 회귀13개와 Simulator 사용자 흐름2개가 통과했다. 한·영 별칭·동명 선택·draft 제외·자료 범위·무관 질의·원문 변경·검색 대기 중 기록 변경·권한 폐기·모델 opt-in·닫기/재열기·미확정 발행 관측을 포함한다. fake 모델은 연결 경로 검사이며 실제 한국어 모델 품질 인증이 아니다.

Simulator에서는 직접 검색→원문→한 인용 저장→같은 위치 재열기, 그리고 주장 명시 저장→재입력 없이 해당 통합 결과 행 확인→해석 표시→그 주장의 PDF 1쪽/강조 영역→결과 복귀를 확인했다. 합성 자료함의 기존9개 파일 SHA는 동일하고 승인한 합성 결과3개만 추가됐다. 실패·중단한 harness 실행을 성공 수에 합산하지 않는다.

이번 배포 정리는 버전·문서 metadata다. 검증한 제품 소스와 대조해 위 증거를 재사용하며 최종 Mac·iOS Simulator 빌드를 확인한다. 새 runtime 테스트나 실기기 사용을 반복하지 않는다. 첨부 아카이브의 태그 경로·바이트·권한·심볼릭 링크·실제 LFS 자산과 모델/OCR provenance를 재해제로 확인한다. 로컬 조사·시안·실행 기록·개인 자료·빌드 캐시는 공개 대상에서 제외한다.

기존 OCR 승인 이관 등 변경하지 않은 기능의 검증은 해당 이전 revision의 증거로 구별한다. 실제 iCloud·전체 suite·모든 화면 크기/VoiceOver·장시간/대용량·전력 시험은 이번 배포에서 수행하지 않는다. Apple OCR Code13의 제거, 모든 한국어·복잡한 표/2D 수식/LaTeX의 정확도와 모든 side effect 부재를 인증하지 않는다.

## 원문과 복구

이 배포는 사용자 자료함을 자동 변경하지 않는다. 기존 인용 이관도 원문·위치 대조와 명시 승인으로만 실행하며 이전 인용·claim/값/단위를 자동 교체하지 않는다. source-only ZIP은 기기 내 초안·작업 기록 전체의 백업이 아니다. 이전 버전으로 돌아갈 때도 원문과 복구 상태를 함께 보존하고 불확실 작업을 새 작업으로 재실행하지 않는다. [SDK·복구](SWIFTPM_SDK.md) · [문서 관리](DOCUMENT_MANAGEMENT.md) · [OCR 이관](OCR_CITATION_MIGRATION.md)

Folio는 [MIT](../LICENSE)다. 타사 코드/모델·런타임은 각 고지를 따른다. [Vendor](../Vendor/README.md) · [OCR 라이선스](../Vendor/PaddleOCR/Licenses)
