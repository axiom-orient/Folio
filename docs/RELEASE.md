# Folio v0.5.1 소스 릴리스

**자료 추가 → 통합 조회 → 원문 확인 → 명시 저장**을 중심으로 불필요한 재입력과 재조회를 줄였다. 기존 자료 관리·개념/주장·한국어 의미 검색·로컬 CPU OCR·Apple OCR 인용 승인 이관을 포함하며 원문·승인·복구 계약을 유지한다. [사용 흐름](FOLIO_REDESIGN.md) · [SDK 계약](SWIFTPM_SDK.md)

## 배포 파일

[GitHub Releases · v0.5.1](https://github.com/axiom-orient/Folio/releases/tag/v0.5.1)의 첨부 파일을 사용한다.

- **Folio-0.5.1-source.tar.gz**: 태그의 공개 소스, 실제 검색/OCR 모델·토크나이저, arm64 OCR 네이티브 런타임과 라이선스.
- **Folio-0.5.1-SHA256SUMS.txt**: 첨부 소스 아카이브의 SHA-256.

```sh
shasum -a 256 -c Folio-0.5.1-SHA256SUMS.txt
tar -xzf Folio-0.5.1-source.tar.gz
```

GitHub 자동 `Source code`와 모델을 실제로 포함한 첨부 아카이브는 다르다. Git checkout은 `v0.5.1` 태그에서 `git lfs pull`이 필요하다. 설치 `.app`·DMG·IPA와 Apple 배포 서명·공증은 제공하지 않는다. [Git LFS 아카이브 안내](https://docs.github.com/en/repositories/managing-your-repositorys-settings-and-features/managing-git-lfs-objects-in-archives-of-your-repository)

## v0.5.0 이후 변경

- **연결을 유지하는 조회:** 전달받은 질문은 최초 한 번 실행한다. 조회에서 해소한 개념을 같은 ID로 연결하고 기존 이름·분야를 다시 입력하지 않는다. 같은 원문 재연결은 정의 표시와 revision을 보존하며, 실제 변경의 기존 CAS와 주장 재검토는 유지한다.
- **원문에서 바로 저장:** 원문 확인 화면에서 기존 주장 저장·용어 연결 폼을 연다. 취소하면 같은 원문으로 복귀한다. 읽기 전용 열기·취소는 불필요한 재조회를 시작하지 않는다. 저장한 인용의 재열기는 계속 읽기 전용이다.
- **정확한 목록 상태:** 검색·저장 갱신을 하나의 요청 수명으로 묶고 늦은 성공·실패·취소가 새 결과를 덮지 않게 한다. 완전한 0건·부분 조회·전체 실패를 구별하며 상세 진단은 펼칠 때 보여 준다.
- **OCR 대조 준비:** 기존 Apple 인용을 열면 이전 저장/미확정 결과를 먼저 관측하고 가능한 첫 대조를 자동 준비한다. 별도 시작 버튼 한 단계를 줄이고 **확인한 새 인용 저장** 승인은 유지한다. 기존 인용·producer·문구·좌표를 덮어쓰지 않는다.
- **한 번의 에이전트 조회:** 선택형 SEMI 어댑터의 기존 `wiki.knowledge_search`가 `include_assertions: true`로 원문과 채택한 주장을 함께 읽는다. 생략/false는 기존 source-only 형식을 유지한다. 큰 응답에서는 주장 전체만 생략하고 부분 상태를 표시하며 인용을 잘라 넣지 않는다.
- **배포 정보·문서:** Mac 개발 번들이 공통 metadata에서 버전을 읽는다. Mac·iOS 버전은0.5.1(6)이다. 이전 후보 안내·중복 릴리스 설명·오래된 메뉴 경로를 현재 계약으로 정리했다.

## 빌드

Xcode27.2, macOS27 / iOS·iPadOS27 이상을 대상으로 한다. 앱과 선택형 OCR의 네이티브 slice는 Apple Silicon Mac·iOS arm64·Simulator arm64다. 검색 모델은 `FolioCore`·`FolioSDKUI`·`FolioUI`의 필수 의존성이 아니며 기본 Folio 앱은 기존 모델을 명시 구성한다.

```sh
export DEVELOPER_DIR=/Applications/Xcode.app/Contents/Developer
./script/build_and_run.sh --build-only
./script/build_ios.sh --local-simulator
```

Mac 명령은 로컬 개발 번들을 만들고 실행하지 않는다. iOS 명령도 개발팀 계정 없이 임시 서명한 Simulator 앱을 빌드하며 설치·실행하지 않는다. iCloud·App Group·확장은 호스트 개발팀이 설정한다. 선택형 SEMI SDK는 별도 구성이며 기본 앱·모바일 SDK의 필수 의존성이 아니다. [Mac](../MacApp/README.md) · [iOS](IOS_IMPLEMENTATION.md)

## 검증 범위

구현 단계에서 핵심 Swift 고유17개와 iOS Simulator 흐름2개가 통과했다. 기본 도구 응답 호환·한국어 검토 별칭·자료 범위·전체 근거 bundle의 응답 한도, 늦은 조회·취소·부분/실패 상태, 원문 재검사·정확한 승인·미확정/손상 복구·버전 정보를 포함한다. OCR 이관의 매개변수 입력11건은 고유7개 검사에 포함되며 별도 성공 수로 더하지 않는다.

Simulator에서는 정상 주장 보존·부분 경고·접힌/펼친 진단·복귀와 자동 OCR 대조·명시 승인·재실행 후 새 위치 재열기를 확인했다. 합성 자료함의 기존10개 파일 SHA는 동일하고 승인한 이관 record1개만 추가됐다. 이전 문구와 새 문구·각 위치를 함께 보존했다.

최종 Mac 개발 앱·arm64 iOS Simulator 앱 빌드와0.5.1(6) 버전·로컬 서명 무결성을 확인했다. 로컬 서명은 Developer ID 배포 서명·공증이나 App Store 인증이 아니다. 이번 배포 정리는 검증된 제품 소스를 대조해 증거를 재사용하며 새 제품 테스트·실기기·전체 suite를 반복하지 않는다. 첨부 아카이브는 태그의 경로·바이트·권한·심볼릭 링크·실제 LFS 자산과 모델/OCR provenance를 재해제로 확인한다.

이전 단계의 원문/직접 인용 저장·개념/주장 연결·한국어 검색 검증은 해당 소스의 증거로 구별해 유지한다. 실제 SEMI SDK 기반 어댑터 회귀와 실프로세스 XPC 연결은 구별하며, 후자를 새로 인증하지 않았다. 실제 iCloud·모든 화면 크기/VoiceOver·대용량/장시간·전력 검사는 수행하지 않았다. 로컬 조사·시안·원시 실행 기록·개인 자료·빌드 캐시는 공개 대상에서 제외한다.

## OCR·수식의 지원 한계

새 검색은 고정 로컬 CPU OCR을 사용한다. **Apple OCR 내부 Code13 자체를 제거한 것은 아니다.** 기존 Apple 영역 인용은 원문 이미지·위치와 새 OCR 문구를 대조하고 명시 승인해 별도 기록으로 이관한다. 일반 옛 reader의 실패를 엔진 자동 전환·재시도·유사 문자열·캐시 전사로 우회하지 않는다.

한국어·표 행·기본 수식의 검증 사례를 모든 문서의 정확도로 일반화하지 않는다. 복잡한2D 수식·병합 표·손글씨·LaTeX의 완전한 인식과 자동 논리적 상충/동치·단위 환산은 제공하지 않는다. `accepted`는 사용자 채택이며 객관적 진실이나 OCR 정답 인증이 아니다. 실제 iPhone의 전력·발열·장시간 성능도 Simulator 결과로 인증하지 않는다. [PDF/OCR 범위](PDF_EVIDENCE.md) · [엔진 비교](OCR_BACKENDS.md) · [이관](OCR_CITATION_MIGRATION.md)

## 원문과 복구

이 배포는 사용자 자료함을 자동 이관하거나 다시 쓰지 않는다. 기존 인용·claim·값·단위를 자동 교체하지 않으며 현재 원문과 정확한 승인 계획을 검사한다. 미확정 작업은 같은 작업의 결과를 관측하고 자동 재실행하지 않는다. 원문 ZIP은 기기 내 초안·작업 기록 전체의 백업이 아니다. 이전 버전으로 돌아갈 때도 원문과 복구 상태를 함께 보존한다. [SDK·복구](SWIFTPM_SDK.md) · [문서 관리](DOCUMENT_MANAGEMENT.md)

Folio는 [MIT](../LICENSE)다. 타사 코드·모델·런타임은 각각의 고지를 따른다. [Vendor](../Vendor/README.md) · [OCR 라이선스](../Vendor/PaddleOCR/Licenses)
