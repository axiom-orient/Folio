# Folio v0.4.0 소스 릴리스

**자료 추가 → 검색 → 원문 확인 → 명시 저장** 흐름을 단순화했다. 자료함에서 PDF·노트 근거를 바로 찾고 원문에서 확인한 한 건을 바로 저장한다. 기존 자료 관리·개념/주장·로컬 CPU OCR·Apple OCR 인용 승인 이관과 원문·승인·복구 계약을 유지한다. [화면과 사용 흐름](FOLIO_REDESIGN.md)

## 배포 파일

[GitHub Releases · v0.4.0](https://github.com/axiom-orient/Folio/releases/tag/v0.4.0)의 첨부 파일을 사용한다.

- **Folio-0.4.0-source.tar.gz**: 태그의 공개 소스, 실제 검색/OCR 모델·토크나이저, arm64 OCR 네이티브 런타임·라이선스.
- **Folio-0.4.0-SHA256SUMS.txt**: 첨부 소스 아카이브의 SHA-256.

같은 폴더에서 확인하고 압축을 푼다.

```sh
shasum -a 256 -c Folio-0.4.0-SHA256SUMS.txt
tar -xzf Folio-0.4.0-source.tar.gz
```

GitHub 자동 `Source code`와 모델을 실제로 포함한 첨부 아카이브를 구별한다. Git checkout은 `v0.4.0` 태그에서 `git lfs pull`이 필요하다. 설치 `.app`·DMG·IPA와 Apple 배포 서명·공증은 이 소스 배포에 포함하지 않는다. [Git LFS 아카이브 안내](https://docs.github.com/en/repositories/managing-your-repositorys-settings-and-features/managing-git-lfs-objects-in-archives-of-your-repository)

## v0.3.0 이후 변경

- **직접 검색·원문 읽기:** 자료함에서 전체 자료 검색으로 바로 진입한다. 키워드가 기본이고 뜻 검색·진단은 옵션에 둔다. 수정하지 않은 PDF 가져오기 노트는 원문을 바로 표시하고 읽던 페이지를 기억한다.
- **확인한 인용 바로 저장:** 원문에서 한 건을 저장한다. 한 건 결과의 중복 저장 버튼·새 노트의 반복 질문 제목을 제거하고, 저장한 인용을 다시 열 때 자료명·PDF 쪽수와 실제 강조 위치를 함께 표시한다. 제목에 담기지 않는 긴 검색 내용과 provenance는 보존한다.
- **화면 단순화:** 주장/용어 저장의 원문 근거를 먼저 보여 주고 선택 입력은 접는다. SDK 목록의 상시 파일 경로·revision·진단을 맥락에 맞게 표시한다. 승인·오류·불확실성은 유지한다.
- **한국어 파일명 수정:** URL이 파일명을 분해해 미수정 PDF 노트를 거부하던 원인을 링크의 정확한 UTF-8 파일명으로 고쳤다. 원문 바이트·SHA 판정은 유지한다.
- **정리:** 중복 노트 전용 의미 검색 UI·발췌 helper·호출자 없는 내부 이동 함수를 제거했다. 관계 제안 검토·승인·이력은 전용 화면에 남겼다. 일회용 시각 검증 harness는 실행 증거와 함께 로컬 보관하고 상시 테스트에서 제거했다. 공개 문서는 현재 동선으로 통합하고 로컬 시안/검증 기록 링크를 제외했다.

원문 검색·정확 검증·승인 writer와 복구 형식은 기존 경로를 사용한다. 새 의존성·생성 backend·자동 승인·그래프 서버는 추가하지 않았다. O4·O5는 [도입 조건](ONTOLOGY_IMPLEMENTATION_PLAN.md)에 따라 후속으로 남긴다.

## 빌드

Xcode27.2에서 확인했다. macOS27 / iOS·iPadOS27 이상, 앱과 선택형 OCR의 네이티브 slice는 Apple Silicon Mac·iOS arm64·Simulator arm64다. SDK 기본 제품은 선택형 OCR/검색 모델 제품과 분리돼 있다.

```sh
export DEVELOPER_DIR=/Applications/Xcode.app/Contents/Developer
./script/build_and_run.sh --build-only
./script/build_ios.sh --local-simulator
```

Mac 명령은 로컬 개발 번들, iOS 명령은 개발팀 계정 없이 임시 서명한 Simulator 빌드다. 설치·실행·프로비저닝·실기기 사용을 요청하지 않는다. iCloud·App Group·확장은 호스트 개발팀이 `Folio.xcodeproj`에서 설정한다. [Mac](../MacApp/README.md) · [iOS](IOS_IMPLEMENTATION.md)

## 검증 범위

UI 개선 단계에서 Mac 앱·SDK UI와 iOS Simulator 빌드, 읽기 위치·NFC/NFD/영문 파일명 회귀를 확인했다. 후속 실제 Simulator의 대표 과업 5종은 Files 가져오기·취소, 새 저장 노트, 여러 검색 결과 중 원문에서 한 건 저장/읽기 전용 재열기와 OCR 비교·승인·종료/재실행이다. 마지막 자료명 표시 수정 뒤 직접 저장·재열기를 다시 확인했다. 재실행과 합성 setup은 고유 기능 검증 수에 중복 합산하지 않는다.

관련 노트 회귀 1개에서 긴 검색 내용 보존·변경 원문 거부·미확정 발행 관측/중복 방지를 확인했다. 두 합성 자료함의 기존 원문·노트 8개·5개 SHA는 같았다. 인용·원문·저장 동선을 시안과 비교했으며 합성 시안의 픽셀 일치나 모든 사용자의 이해도를 인증한 것은 아니다.

배포 정리는 호출자 없는 내부 wrapper 제거와 문서·버전 metadata 정리다. 기능 바이트와 기존 증거를 대조해 재사용하고 최종 Mac·Simulator 앱 컴파일만 확인한다. 새 제품 테스트·실기기 실행을 반복하지 않는다. 첨부 아카이브는 태그의 경로·바이트·권한·심볼릭 링크·실제 LFS 자산과 라이선스/모델 provenance를 재해제로 검사한다.

이전 OCR 이관 단계의 Mac 핵심14개·Simulator UI1개는 이전 단계의 증거로 구별하며 위 UI 과업과 합산하지 않는다. 실기기·실제 iCloud·전체 suite·모든 화면 크기/접근성·장시간/대규모·전력 시험은 이번 배포에서 수행하지 않는다. Apple Code13 자체의 제거·한국어 문서 전체·복잡한 표/2D 수식/LaTeX·객관적 진실을 인증하지 않는다.

## 원문과 복구

이 배포는 사용자 자료함을 자동 변경하지 않는다. 기존 인용 이관도 사용자 대조·명시 승인으로만 실행하며 기존 claim/값/단위를 자동 교체하지 않는다. 자료함의 source-only ZIP은 기기 내 초안·작업 기록 전체의 백업이 아니다. 이전 버전으로 돌아갈 때도 원문과 복구 상태를 함께 보존하고 불확실 작업을 새 작업으로 재실행하지 않는다. 새 role을 모르는 구버전에서도 기존 노트는 읽을 수 있는 Markdown으로 남는다. [SDK·복구](SWIFTPM_SDK.md) · [문서 관리](DOCUMENT_MANAGEMENT.md) · [OCR 이관](OCR_CITATION_MIGRATION.md)

Folio는 [MIT](../LICENSE)다. 타사 코드/모델·런타임은 각 고지를 따른다. [Vendor](../Vendor/README.md) · [OCR 라이선스](../Vendor/PaddleOCR/Licenses)
