# Folio v0.5.2 소스 릴리스

v0.5.1의 통합 조회·원문 확인·명시 저장·OCR 이관을 유지한 수정 릴리스다. 앱·확장 metadata는 **0.5.2(7)**이다.

## 변경

- 명시 checkpoint 뒤 예약된 복구 쓰기를 취소해 같은 내용을 다시 기록하지 않는다. 원문 저장·CAS·초안 보존 계약은 유지한다.
- 출력 전용 Vault manifest의 불필요한 decoding을 제거한다. 출력 JSON은 같다.
- provider 종료 검사는 반복 횟수로 완료를 추정하지 않고 실제 작업 완료를 기다린다. 공개 API와 제품 검색 동작은 같다.
- 앱·확장 버전을 일치시킨다.

## 배포 파일

[GitHub Releases · v0.5.2](https://github.com/axiom-orient/Folio/releases/tag/v0.5.2)의 **Folio-0.5.2-source.tar.gz**와 **Folio-0.5.2-SHA256SUMS.txt**를 같은 폴더에 받는다.

```sh
shasum -a 256 -c Folio-0.5.2-SHA256SUMS.txt
tar -xzf Folio-0.5.2-source.tar.gz
```

첨부 소스에는 실제 검색/OCR 모델·토크나이저·arm64 OCR 런타임과 라이선스를 포함한다. GitHub 자동 Source code의 LFS 포인터와 구별한다. 설치 앱·DMG·IPA는 제공하지 않는다.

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

최종 Mac 개발 앱·arm64 iOS Simulator 앱 빌드와0.5.1(6) 버전·로컬 서명 무결성을 확인했다. 로컬 서명은 Developer ID 배포 서명·공증이나 App Store 인증이 아니다. 0.5.2는 이 빌드·화면 근거를 재사용하고 변경 owner의 저장·provider 종료 회귀만 확인한다. 전체 suite·부하·실기기를 다시 실행하지 않았다. 첨부 아카이브는 태그의 경로·바이트·권한·심볼릭 링크·실제 LFS 자산과 모델/OCR provenance를 재해제로 확인한다.

이전 단계의 원문/직접 인용 저장·개념/주장 연결·한국어 검색 검증은 해당 소스의 증거로 구별해 유지한다. 실제 SEMI SDK 기반 어댑터 회귀와 실프로세스 XPC 연결은 구별하며, 후자를 새로 인증하지 않았다. 실제 iCloud·모든 화면 크기/VoiceOver·대용량/장시간·전력 검사는 수행하지 않았다. 로컬 조사·시안·원시 실행 기록·개인 자료·빌드 캐시는 공개 대상에서 제외한다.

## OCR·수식의 지원 한계

새 검색은 고정 로컬 CPU OCR을 사용한다. **Apple OCR 내부 Code13 자체를 제거한 것은 아니다.** 기존 Apple 영역 인용은 원문 이미지·위치와 새 OCR 문구를 대조하고 명시 승인해 별도 기록으로 이관한다. 일반 옛 reader의 실패를 엔진 자동 전환·재시도·유사 문자열·캐시 전사로 우회하지 않는다.

한국어·표 행·기본 수식의 검증 사례를 모든 문서의 정확도로 일반화하지 않는다. 복잡한2D 수식·병합 표·손글씨·LaTeX의 완전한 인식과 자동 논리적 상충/동치·단위 환산은 제공하지 않는다. `accepted`는 사용자 채택이며 객관적 진실이나 OCR 정답 인증이 아니다. 실제 iPhone의 전력·발열·장시간 성능도 Simulator 결과로 인증하지 않는다. [PDF/OCR 범위](PDF_EVIDENCE.md) · [엔진 비교](OCR_BACKENDS.md) · [이관](OCR_CITATION_MIGRATION.md)

## 원문과 복구

이 배포는 사용자 자료함을 자동 이관하거나 다시 쓰지 않는다. 기존 인용·claim·값·단위를 자동 교체하지 않으며 현재 원문과 정확한 승인 계획을 검사한다. 미확정 작업은 같은 작업의 결과를 관측하고 자동 재실행하지 않는다. 원문 ZIP은 기기 내 초안·작업 기록 전체의 백업이 아니다. 이전 버전으로 돌아갈 때도 원문과 복구 상태를 함께 보존한다. [SDK·복구](SWIFTPM_SDK.md) · [문서 관리](DOCUMENT_MANAGEMENT.md)

Folio는 [MIT](../LICENSE)다. 타사 코드·모델·런타임은 각각의 고지를 따른다. [Vendor](../Vendor/README.md) · [OCR 라이선스](../Vendor/PaddleOCR/Licenses)
