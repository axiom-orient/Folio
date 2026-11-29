# Folio v0.3.0 소스 릴리스

**자료 관리·검색·원문 확인·개념과 주장 저장·복구**에 로컬 CPU OCR과 기존 Apple OCR 인용의 승인 이관을 더했다. 현재 원문에서 인용을 확인하고 사용자 승인으로 저장한다. [플랫폼 구성](KNOWLEDGE_PLATFORM_IMPLEMENTATION.md) · [후속 도입 조건](ONTOLOGY_IMPLEMENTATION_PLAN.md)

## 배포 파일

[GitHub Releases · v0.3.0](https://github.com/axiom-orient/Folio/releases/tag/v0.3.0)의 첨부 파일을 사용한다.

- **Folio-0.3.0-source.tar.gz**: 태그의 공개 소스, 실제 검색/OCR 모델·토크나이저, arm64 OCR 네이티브 런타임·라이선스.
- **Folio-0.3.0-SHA256SUMS.txt**: 첨부 소스 아카이브의 SHA-256.

같은 폴더에서 확인하고 압축을 푼다.

```sh
shasum -a 256 -c Folio-0.3.0-SHA256SUMS.txt
tar -xzf Folio-0.3.0-source.tar.gz
```

GitHub 자동 `Source code`와 모델을 실제로 포함한 첨부 아카이브를 구별한다. Git checkout은 `v0.3.0` 태그에서 `git lfs pull`이 필요하다. 설치 `.app`·DMG·IPA와 Apple 배포 서명·공증은 이번 소스 배포에 포함하지 않는다. [Git LFS 아카이브 안내](https://docs.github.com/en/repositories/managing-your-repositorys-settings-and-features/managing-git-lfs-objects-in-archives-of-your-repository)

## v0.2.0 이후 변경

- **로컬 CPU OCR:** PP-OCRv5 한국어 모바일 검출/인식과 MNN3.6.2·최소 OpenCV5.1.0을 연결했다. 필요한 이미지 영역만 처리하고 기존 텍스트와 중복되지 않게 한다. 실제 CTC 위치와 역변환을 사용한다. Python·모델 다운로드·GPU/ANE·실패 후 엔진 전환은 없다. [선정·한계](OCR_BACKENDS.md)
- **기존 인용의 승인 이관:** 이전 문구/위치와 새 OCR 결과를 원문에서 대조해 선택한 새 인용을 별도 기록한다. 옛 PDF·소유 노트·인용 노트·descriptor를 보존한다. 재실행 후에도 승인한 새 위치를 열고 미확정 저장은 관측만 한다. [사용·계약](OCR_CITATION_MIGRATION.md)
- **SDK 검색·정책:** 의미 검색은 embedding/관련성 모델 쌍과 정확한 모델별 정책을 명시한다. 미설정·불일치는 작업 전에 거부하고 키워드 검색은 유지한다. [SDK](SWIFTPM_SDK.md)
- **읽기 전용 비교·구조:** 저장한 주장의 원문 표현 차이/미기재와 선택 PDF의 표·셀·좌표를 제공한다. claim·단위·수식 의미를 자동 확정하거나 수정하지 않는다.
- **정리:** 중복된 단계별 계획과 실험 설명을 현재 기능·사용법·계약으로 통합했다. 로컬 검증/조사 이력과 개인 경로는 공개 패키지에서 제외했다. 개인 클라우드 자료함에 묶인 과거 기기 점검/관리 스크립트8개를 보관하고 테스트 대상에서 제거했다. 기본 계획은 독립 OCR 검사로 지정했다. 공개 SDK·옛 reader·원문 writer·승인·영수증·복구 형식은 유지했다.

O4 다중 관계 탐색과 O5 생성형 설명은 필요성이 확인될 때만 도입한다. 기본 생성 backend·자동 승인·그래프 서버를 추가하지 않았다.

## 빌드

Xcode27.2에서 확인했다. macOS27 / iOS·iPadOS27 이상, 앱과 선택형 OCR의 네이티브 slice는 Apple Silicon Mac·iOS arm64·Simulator arm64다. SDK 기본 제품은 선택형 OCR/검색 모델 제품과 분리돼 있다.

```sh
export DEVELOPER_DIR=/Applications/Xcode.app/Contents/Developer
./script/build_and_run.sh --build-only
./script/build_ios.sh --local-simulator
```

Mac 명령은 로컬 개발 번들, iOS 명령은 개발팀 계정 없이 임시 서명한 Simulator 빌드다. 설치·실행·프로비저닝·실기기 사용을 요청하지 않는다. iCloud·App Group·확장은 호스트 개발팀이 `Folio.xcodeproj`에서 설정한다. [Mac](../MacApp/README.md) · [iOS](IOS_IMPLEMENTATION.md)

## 검증 범위

인용 이관 최종 구현은 **Mac 핵심 회귀 고유14개 PASS**와 **iOS Simulator 실제 앱 UI1개 PASS**다. setup1개는 합성 로컬 자료함 준비이며 회귀 수에 합산하지 않는다. 앱에서 기존 인용 열기→새 OCR 대조→위치 전환→승인→종료/재실행→새 위치 열기를 수행했다. PDF·소유 노트·기존 인용 노트의 SHA는 같고 이관 기록은1개였다. 의도적으로 이전 저장값41을 둔 합성 자료에서 실제 원문/새 OCR의42와 두 기록을 구별했다.

회귀는 원문·노트 변경, 선택/계획 바꿔치기, CAS, 이전 O2 기록, committed/uncertain 관측, 손상/유실된 복구 binding과 남아 있는 intent/영수증을 포함한다. 이관 완료 화면은 새 위치 검사가 끝난 뒤 표시하도록 보완했다. UI 통과 후 backend의 호환/복구 보완은 관련 Mac 회귀와 현재 iOS 앱 빌드로 확인했다.

앞선 CPU OCR 단계의 고유15개 Swift 회귀·8개 C++ 계약 그룹·Simulator1개는 그 단계의 결과다. 이번14개와 중복 합산하지 않는다. 모델/기능 코드 바이트가 일치하는 기존 증거를 재사용하고 배포 정리에서는 새 제품 테스트를 반복하지 않았다. 변경한 Simulator 테스트 구성은 `build-for-testing`으로 컴파일만 확인했다. 아카이브는 태그의 파일·권한·심볼릭 링크·실제 LFS 자산을 재해제해 검사한다.

실기기·실제 iCloud·전체 suite·장시간/대규모·전력 시험은 이번 배포에서 수행하지 않았다. 과거 실기기 결과를 현재 버전의 새 인증으로 승계하지 않는다. Apple Code13 자체의 제거·한국어 문서 전체·복잡한 표/2D 수식/LaTeX·객관적 진실을 인증하지 않는다.

## 원문과 복구

이 배포는 사용자 자료함을 자동 변경하지 않는다. 기존 인용 이관도 사용자 대조·명시 승인으로만 실행하며 기존 claim/값/단위를 자동 교체하지 않는다. source-only ZIP은 기기 내 초안·작업 기록 전체의 백업이 아니다. 이전 버전으로 돌아갈 때도 원문과 복구 상태를 함께 보존하고 불확실 작업을 새 작업으로 재실행하지 않는다. 새 role을 모르는 구버전에서도 기존 노트는 읽을 수 있는 Markdown으로 남는다. [SDK·복구](SWIFTPM_SDK.md) · [문서 관리](DOCUMENT_MANAGEMENT.md)

Folio는 [MIT](../LICENSE)다. 타사 코드/모델·런타임은 각 고지를 따른다. [Vendor](../Vendor/README.md) · [OCR 라이선스](../Vendor/PaddleOCR/Licenses)
