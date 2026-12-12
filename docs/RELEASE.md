# Folio v0.7.2

[GitHub 소스 릴리스](https://github.com/axiom-orient/Folio/releases/tag/v0.7.2) · [개인 온톨로지](KNOWLEDGE_PLATFORM_IMPLEMENTATION.md) · [SDK](SWIFTPM_SDK.md)

## 0.7.2의 변경 사항

- 앱, Spotlight 확장, SDK와 예제의 최소 버전을 iOS·iPadOS 17로 낮췄다. 독립 온톨로지 패키지는 iOS 16, Mac 앱은 macOS 27을 유지한다.
- PDF 표·구조 인식은 26 이상에서 제공한다. 일반 OCR과 인용 열기는 17부터 사용할 수 있다.
- Apple 기기 내 자동 추출은 26.4 이상에서 기기와 모델의 준비 상태를 확인한 뒤 실행한다. 생성할 수 없어도 기존 제안의 검토·채택과 지식 조회는 유지한다.
- [설계 원칙](../AGENTS.md)에 코어의 책임과 플랫폼 기능의 경계를 명시했다. 저장 형식은 바뀌지 않았다.

## 받기

GitHub에 첨부한 `Folio-0.7.2-source.bundle`에는 태그·Git 이력·소스·라이선스와 LFS 포인터가 들어 있다. `Folio-0.7.2-SHA256SUMS.txt`로 파일을 확인한다. GitHub의 자동 생성 소스 압축 파일과 다른 형식이다.

```sh
shasum -a 256 -c Folio-0.7.2-SHA256SUMS.txt
GIT_LFS_SKIP_SMUDGE=1 git clone --branch v0.7.2 Folio-0.7.2-source.bundle Folio
cd Folio
git remote set-url origin https://github.com/axiom-orient/Folio.git
git fetch origin main
```

GitHub에서 직접 시작할 때는 위 명령 대신 다음 명령을 사용한다.

```sh
GIT_LFS_SKIP_SMUDGE=1 git clone --branch v0.7.2 https://github.com/axiom-orient/Folio.git
cd Folio
```

## 빌드

독립 코어는 Swift tools 6.3, macOS 13·iOS 16 이상을 대상으로 한다. 별도 모델을 내려받지 않아도 된다.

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

앱과 Spotlight 확장은 0.7.2(12), MCP 구현은 0.7.2이다. Xcode 27.2에서 SEMI 연동을 켠 개발 서명 Mac 앱과 Spotlight 확장을 빌드했다. 로컬 연동 빌드는 SEMIProviderSDK가 지정한 SwiftMCP 리비전을 사용한다. 공개 저장소의 독립 빌드는 SwiftMCP 0.4.4를 사용한다.

- iPhone·iPad용 무서명 Release 빌드에서 앱과 Spotlight 확장의 설치 정보와 실행 파일 모두 최소 버전 17.0을 확인했다. SDK 예제 앱도 17.0을 대상으로 빌드했다. iOS 17 기기와 시뮬레이터에서는 실행을 확인하지 못했다.
- iOS 27.0 시뮬레이터에서 앱 실행과 자료 목록을 확인했다. 기기 내 생성 모델 없이 한국어·수식 OCR, 두 단 구분, 저장한 PDF 인용 다시 열기를 검증했다.
- Mac에서 MCP 암호화 연결을 통한 호출과 취소, 잘못된 키와 프로토콜 거부, 메시지 크기 제한을 확인했다.

GitHub에는 소스와 체크섬만 제공한다. 설치 앱·공증 패키지·App Store 배포는 포함하지 않는다. Folio의 [MIT 라이선스](../LICENSE)와 [타사 고지](../Vendor/README.md)를 참고한다.
