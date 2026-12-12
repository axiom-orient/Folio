# Folio v0.7.1

[GitHub 소스 릴리스](https://github.com/axiom-orient/Folio/releases/tag/v0.7.1) · [개인 온톨로지](KNOWLEDGE_PLATFORM_IMPLEMENTATION.md) · [SDK](SWIFTPM_SDK.md)

## 0.7.1의 변경 사항

- 이름과 별칭 조회는 일치한 개념에만 1,000건 한도를 적용한다. 이름이 겹치면 ID를 선택한다.
- 저장 대기 중에는 파일 판본을 확인한다. 이번 버전에서 저장한 주장은 연결된 개념의 이름이나 별칭만 바뀌어도 유지된다. 의미 해시가 없는 기존 주장은 판본이 바뀌면 다시 검토해야 한다.
- 원문과 연결을 확인한 긍정·부정 관계만 모순으로 판정한다. 근거가 바뀐 기록은 보존하고 재확인이 필요하다고 표시한다.
- 겹친 순환 전체를 추론에서 제외한다. 여러 경로로 이어지는 상하 관계와 관련 관계가 충돌하면 해당 구간을 지나는 추론만 막는다.

모순 판별은 조건·값·단위·판본이 일치하는 구조화된 관계에 적용한다. 자유 문장의 진위 판정이나 단위 변환은 지원하지 않는다.

## 받기

GitHub에 첨부한 `Folio-0.7.1-source.bundle`에는 태그·Git 이력·소스·라이선스와 LFS 포인터가 들어 있다. `Folio-0.7.1-SHA256SUMS.txt`로 파일을 확인한다. GitHub의 자동 생성 소스 압축 파일과 다른 형식이다.

```sh
shasum -a 256 -c Folio-0.7.1-SHA256SUMS.txt
GIT_LFS_SKIP_SMUDGE=1 git clone --branch v0.7.1 Folio-0.7.1-source.bundle Folio
cd Folio
git remote set-url origin https://github.com/axiom-orient/Folio.git
git fetch origin main
```

GitHub에서 직접 시작할 때는 위 명령 대신 다음 명령을 사용한다.

```sh
GIT_LFS_SKIP_SMUDGE=1 git clone --branch v0.7.1 https://github.com/axiom-orient/Folio.git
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

앱과 Spotlight 확장은 0.7.1(11), MCP 구현은 0.7.1이다. Xcode 27.2에서 SEMI 연동을 켠 개발 서명 Mac 앱과 Spotlight 확장을 빌드했다. 로컬 연동 빌드는 SEMIProviderSDK가 지정한 SwiftMCP 리비전을 사용한다. 공개 저장소의 독립 빌드는 SwiftMCP 0.4.4를 사용한다.

v0.7.1에서 독립 규칙 7개와 SDK·앱 연동 33개 테스트를 통과했다. 1,001개 개념의 이름 조회, 순환과 다중 경로, 별칭과 정의 수정, 원문이 바뀐 반론, 추출 제안의 채택과 조건 보존을 확인했다. 기기 내 모델의 추출 정확도, iCloud 다중 기기 동기화와 iOS 실행은 이번 검증에 포함하지 않았다.

GitHub에는 소스와 체크섬만 제공한다. 설치 앱·공증 패키지·App Store 배포는 포함하지 않는다. Folio의 [MIT 라이선스](../LICENSE)와 [타사 고지](../Vendor/README.md)를 참고한다.
