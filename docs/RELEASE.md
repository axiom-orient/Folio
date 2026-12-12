# Folio v0.8.0

[GitHub 소스 릴리스](https://github.com/axiom-orient/Folio/releases/tag/v0.8.0) · [개인 온톨로지](KNOWLEDGE_PLATFORM_IMPLEMENTATION.md) · [SDK](SWIFTPM_SDK.md)

## 0.8.0의 변경 사항

- 독립 온톨로지 코어의 최소 버전을 iOS·iPadOS 17로 올려 SDK 및 앱과 통일했다. 독립 코어는 macOS 13, Mac 앱과 SDK는 macOS 27을 유지한다.
- [설계 원칙](../AGENTS.md)에 따라 기록의 출처를 검사하는 `KnowledgeProvenance`를 `FolioOntology`에서 `FolioKnowledge`로 옮겼다. 출처 검증 오류는 `WikiError.invalidSource`로 반환한다.
- 긴 계층이 개념 식별자 순서 때문에 거부되거나, 증명 표시 제한 때문에 유효한 결론을 놓치던 문제를 고쳤다.
- 관계에 추가로 연결한 개념에서도 그 주장을 찾는다. `folio_query`는 주장별 조건·값·단위·판본을 전달한다. 인용 구절은 별도 근거 조회로만 읽는다.
- 사용자가 같은 개념에 변경된 원문 위치를 다시 채택하면 이전 위치는 이력으로 보존한다. 기존 자료함을 일괄 변환하지 않는다.

## 받기

GitHub에 첨부한 `Folio-0.8.0-source.bundle`에는 태그·Git 이력·소스·라이선스와 LFS 포인터가 들어 있다. `Folio-0.8.0-SHA256SUMS.txt`로 파일을 확인한다. GitHub의 자동 생성 소스 압축 파일과 다른 형식이다.

```sh
shasum -a 256 -c Folio-0.8.0-SHA256SUMS.txt
GIT_LFS_SKIP_SMUDGE=1 git clone --branch v0.8.0 Folio-0.8.0-source.bundle Folio
cd Folio
git remote set-url origin https://github.com/axiom-orient/Folio.git
git fetch origin main
```

GitHub에서 직접 시작할 때는 위 명령 대신 다음 명령을 사용한다.

```sh
GIT_LFS_SKIP_SMUDGE=1 git clone --branch v0.8.0 https://github.com/axiom-orient/Folio.git
cd Folio
```

## 빌드

독립 코어는 Swift tools 6.3, macOS 13·iOS 17 이상을 대상으로 한다. 별도 모델을 내려받지 않아도 된다.

```sh
export DEVELOPER_DIR=/Applications/Xcode.app/Contents/Developer
swift test --package-path Ontology
```

앱은 macOS 27 이상과 iOS·iPadOS 17 이상을 대상으로 한다. 검색 모델과 OCR 런타임은 Git LFS에서 준비한다. [Git 용량 관리](GIT_STORAGE.md) · [Mac 구성](../MacApp/README.md) · [iOS 구성](IOS_IMPLEMENTATION.md)

```sh
python3 script/git_storage.py setup
python3 script/git_storage.py prepare
./script/build_and_run.sh --build-only
./script/build_ios.sh --local-simulator
```

## 확인 범위

앱과 Spotlight 확장은 0.8.0(13), MCP 구현은 0.8.0이다. Xcode 27.2와 Swift tools 6.3을 사용했다.

- 독립 코어 테스트 9건에서 계층 순서, 중복 증명, 부정된 중간 결론과 모순 처리를 확인했다.
- SDK·저장·앱 공용 코드의 관련 테스트 36건에서 출처 구분, 제안 검토와 채택, 원문 변경과 재연결, 조회와 모순 판별을 확인했다. 자동 추출 흐름은 고정된 응답을 주는 제공자로 검사했다. 실제 Apple 모델의 추출 정확도는 이번 검증에 포함하지 않았다.
- 독립 코어의 iOS 빌드와 앱·Spotlight 확장의 무서명 Release 빌드에서 최소 버전 17.0을 확인했다. iOS 17 기기나 시뮬레이터에서 실행하지는 않았다.
- Mac에서 개발 서명한 앱과 Spotlight 확장의 서명을 검증하고 앱을 실행했다. 공개 패키지는 SwiftMCP 0.4.4를 사용한다. 이 Mac의 설치본은 기존 선택형 연동을 유지해 로컬 SDK가 지정한 리비전으로 빌드했다.

GitHub에는 소스와 체크섬만 제공한다. 설치 앱·공증 패키지·App Store 배포는 포함하지 않는다. Folio의 [MIT 라이선스](../LICENSE)와 [타사 고지](../Vendor/README.md)를 참고한다.
