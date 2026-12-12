# Folio v0.7.0

[GitHub 소스 릴리스](https://github.com/axiom-orient/Folio/releases/tag/v0.7.0) · [개인 온톨로지](KNOWLEDGE_PLATFORM_IMPLEMENTATION.md) · [SDK](SWIFTPM_SDK.md)

## 적용 범위

- **독립 코어**인 `FolioOntology`가 개념 종류, 관계 정의, 명제, 충돌과 추론을 담당한다. 저장·OCR·모델·화면은 코어 밖에 있다. 루트 패키지도 같은 소스를 사용한다.
- **지식 조회**는 이름·별칭에서 시작해 정의, 직접 주장, 원문 근거, 분류, 추론의 전제와 모순을 함께 반환한다. 동명이의어는 사용자가 선택한다.
- **자동 추출**은 개념·주장·관계를 제안한다. 채택 전에는 추론에 쓰지 않는다. PDF의 판독 품질이 낮은 구절은 모델 입력에서 제외하고 제외 범위를 기록한다.
- **개발 API가 변경됐다.** 관계 정의와 참조를 직접 다루면 `FolioOntology`를 가져와 `OntologyProfile`, `RecordReference`, `ConceptKind`, `AssertionPolarity` 등을 사용한다. 기기 내 추출기는 `FolioCore`에서 제공한다. 기존 ID만 참조하는 연결과 개념 자체의 변경을 구분한다.

모순 판별은 조건·값·단위·판본이 일치하는 구조화된 관계의 긍정과 부정을 비교한다. 자유 문장의 진위 판정, 단위 변환, 임의 논리 규칙 실행은 범위 밖이다.

## 받기

GitHub에 첨부한 `Folio-0.7.0-source.bundle`에는 태그·Git 이력·소스·라이선스와 LFS 포인터가 들어 있다. `Folio-0.7.0-SHA256SUMS.txt`로 파일을 확인한다. GitHub의 자동 생성 소스 압축 파일과 다른 형식이다.

```sh
shasum -a 256 -c Folio-0.7.0-SHA256SUMS.txt
GIT_LFS_SKIP_SMUDGE=1 git clone --branch v0.7.0 Folio-0.7.0-source.bundle Folio
cd Folio
git remote set-url origin https://github.com/axiom-orient/Folio.git
git fetch origin main
```

GitHub에서 직접 시작할 때는 위 명령 대신 다음 명령을 사용한다.

```sh
GIT_LFS_SKIP_SMUDGE=1 git clone --branch v0.7.0 https://github.com/axiom-orient/Folio.git
cd Folio
```

## 빌드

독립 코어는 Swift tools 6.3, macOS 13·iOS 16 이상을 대상으로 한다. 별도 모델을 내려받지 않아도 된다.

```sh
export DEVELOPER_DIR=/Applications/Xcode.app/Contents/Developer
swift test --package-path Ontology
```

앱은 macOS 27·iOS 27 이상을 대상으로 한다. 검색 모델과 OCR 런타임은 Git LFS에서 준비한다. [Git 용량 관리](GIT_STORAGE.md) · [Mac 구성](../MacApp/README.md) · [iOS 구성](IOS_IMPLEMENTATION.md)

```sh
python3 script/git_storage.py setup
python3 script/git_storage.py prepare
./script/build_and_run.sh --build-only
./script/build_ios.sh --local-simulator
```

앱과 Spotlight 확장은 0.7.0(10), MCP 구현은 0.7.0이다. Xcode 27.2에서 독립 규칙, 채택·조회·추론·모순, 기기 내 한국어 추출, PDF 입력 필터를 확인했다. 개발 서명 Mac 앱, arm64 iOS Simulator 앱, CLI와 MCP를 빌드했다. iCloud 다중 기기 동기화, iPhone·iPad 실기기 실행, 개별 문서의 추출 정확도는 이번 확인 범위에서 제외했다.

GitHub에는 소스와 체크섬만 제공한다. 설치 앱·공증 패키지·App Store 배포는 포함하지 않는다. Folio의 [MIT 라이선스](../LICENSE)와 [타사 고지](../Vendor/README.md)를 참고한다.
