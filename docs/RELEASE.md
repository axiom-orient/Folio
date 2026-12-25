# Folio v0.9.1

[GitHub 소스 릴리스](https://github.com/axiom-orient/Folio/releases/tag/v0.9.1) · [개인 온톨로지](KNOWLEDGE_PLATFORM_IMPLEMENTATION.md) · [SDK](SWIFTPM_SDK.md)

## 0.9.1의 변경 사항

- 원문과 함께 보낸 사진과 글의 개수를 자료 대화의 질문 위에 표시한다. 답변을 받은 뒤에는 사진 데이터를 자료 대화 기록에 따로 보관하지 않는다.

## 0.9.0의 변경 사항

- 독립 Folio 앱의 자료와 지식 화면, iOS 테마 주입, 원문 선택과 현재 판본 확인을 추가했다. 근거리 전송은 iPhone에서 해당 기능을 열 때 시작한다.
- Runo는 Folio의 자료함과 원문 검색을 사용한다. 입력 중 찾은 원문을 확인하거나 구절을 직접 선택할 수 있다. 선택한 모델에 전달한 첨부는 원문의 직접 인용으로 채택하지 않는다.
- Folio SDK는 독립적으로 사용할 수 있다. 연동 앱을 빌드할 때만 두 저장소를 나란히 둔다. [구성과 확인 범위](FOLIO_RUNO_IMPLEMENTATION_PLAN.md)를 참고한다.

## 받기

GitHub에 첨부한 `Folio-0.9.1-source.bundle`에는 태그·Git 이력·소스·라이선스와 LFS 포인터가 들어 있다. `Folio-0.9.1-SHA256SUMS.txt`로 파일을 확인한다. GitHub의 자동 생성 소스 압축 파일과 다른 형식이다.

```sh
shasum -a 256 -c Folio-0.9.1-SHA256SUMS.txt
GIT_LFS_SKIP_SMUDGE=1 git clone --branch v0.9.1 Folio-0.9.1-source.bundle Folio
cd Folio
git remote set-url origin https://github.com/axiom-orient/Folio.git
git fetch origin main
```

GitHub에서 직접 시작할 때는 위 명령 대신 다음 명령을 사용한다.

```sh
GIT_LFS_SKIP_SMUDGE=1 git clone --branch v0.9.1 https://github.com/axiom-orient/Folio.git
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

소스 배포 버전이다. 독립 앱과 Runo 내장 UI를 iPhone 15에서 실행했다. 두 앱은 저장 공간이 분리되며 자동으로 동기화하지 않는다. 앱의 기존 빌드 번호와 MCP 프로토콜 표기는 유지했다. 소스 번들은 Git LFS 포인터를 포함한다. 별도 모델 파일까지 복원됐다는 의미는 아니다.

GitHub에는 소스와 체크섬만 제공한다. 설치 앱·공증 패키지·App Store 배포는 포함하지 않는다. Folio의 [MIT 라이선스](../LICENSE)와 [타사 고지](../Vendor/README.md)를 참고한다.
