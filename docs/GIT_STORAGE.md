# Git 용량 관리

일반 Git 객체보다 검색·OCR 모델과 네이티브 라이브러리의 LFS 캐시가 크다. 자산 약 426 MiB를 작업 폴더와 `.git/lfs/objects` 양쪽에 보관하던 구조에서, 빌드에 필요한 작업 폴더 사본을 유지하고 원격에 보관된 캐시를 회수한다. 공개 커밋 이력과 모델의 바이트는 바꾸지 않는다.

## 현재 개발 소스 준비

Python 3과 Git LFS가 필요하다. 아래 스크립트는 v0.6.1부터 제공한다.

```sh
python3 script/git_storage.py setup
python3 script/git_storage.py prepare
```

`setup`은 이 저장소에만 자동 LFS 다운로드 생략, 최근 브랜치 선행 다운로드 중지, 정리 시 원격 확인을 설정한다. 기존 LFS pre-push 훅을 유지하며 5 MiB를 넘는 새 일반 Git blob을 막는 pre-commit 훅을 설치한다. 이미 HEAD에 있는 동일 객체의 이동은 허용한다. 다른 커밋 훅이나 `core.hooksPath`가 있으면 덮어쓰지 않고 수동 통합 위치를 안내한다. 훅은 로컬 검사이므로 `--no-verify`로 생략할 수 있다.

`prepare`는 LFS 포인터의 SHA-256·크기로 작업 자산을 검사한다. 파일이 없거나 포인터만 있으면 현재 자산을 내려받고, 원격에서 확인한 캐시 사본을 정리한다. 이미 준비한 자산은 다시 다운로드하지 않는다. 직접 수정한 자산은 덮어쓰지 않으며 먼저 커밋하거나 복원하도록 안내한다. Mac·iOS 빌드 스크립트가 이 단계를 자동 실행한다. Xcode나 `swift test`를 직접 실행하기 전에는 준비 명령을 실행한다. 릴리스 소스 bundle을 Git으로 clone하면 같은 준비·빌드 경로를 사용한다. 기존 모델 포함 소스 아카이브의 빌드 경로는 유지한다.

자산이 준비되어 있으면 오프라인 빌드가 가능하다. 원격 확인이 실패하면 캐시를 남기고 빌드를 계속한다. 새 모델 버전이나 다른 브랜치의 자산을 처음 준비하려면 네트워크가 필요하다. `git lfs pull` 또는 Git의 clean 필터가 캐시를 다시 만들 수 있으므로 용량이 늘면 다음 빌드 준비나 정리 명령으로 회수한다. 캐시 크기를 실시간으로 강제 제한하지는 않는다.

## 기존 캐시 정리

```sh
python3 script/git_storage.py compact --dry-run
python3 script/git_storage.py compact
git gc
du -sh .git
```

Git LFS의 `prune --force --verify-remote --verify-unreachable --when-unverified=halt`를 사용한다. 원격에서 확인할 수 없으면 정리를 중단하고, 아직 push하지 않은 LFS 객체는 Git LFS가 보존한다. 작업 자산 검증에 실패하거나 사용자 지정 `lfs.storage`가 있으면 정리를 거부한다. 공유 캐시에 다른 저장소의 객체가 있을 수 있기 때문이다. Git LFS 버전에 따라 현재 체크아웃 캐시가 보존될 수 있으므로 `compact --dry-run` 결과를 확인한다.

캐시 삭제 후 `git lfs fsck`는 로컬 캐시가 없다고 보고할 수 있다. 작업 자산 검증에는 `prepare`를 사용한다. 전체 LFS 캐시를 복원하려면 `git lfs fetch --all`을 실행한다. 기본 자동 다운로드로 돌아가려면 `git lfs install --local --force`를 실행한다.

새 필수 바이너리는 `.gitattributes`에 LFS 경로를 추가한 뒤 stage한다. 이미 stage했다면 `git add --renormalize 경로`로 포인터로 바꾼다. 빌드·검증 결과는 외부 빌드 경로를 사용하고, 저장소 안에 생성한다면 `.gitignore`에 구체적인 경로를 추가한다. 기존 두 원본 tokenizer JSON은 일반 Git 이력에 남아 있지만 압축된 Git 객체 전체가 작으므로 이력을 다시 써서 제거하지 않는다. 모델 정밀도 축소는 검색·OCR 품질 검증이 필요하므로 이 정리에서는 수행하지 않는다.

## 소스 릴리스

`python3 script/package_release.py --tag v0.6.1 --output /외부/배포/폴더`는 Git bundle과 체크섬을 만든다. 태그 소스를 다시 clone해 경로·바이트·권한·심볼릭 링크·LFS 포인터를 대조하고, 50 MiB 소스 패키지 예산을 적용한다. 모델 포함 압축파일을 릴리스마다 새로 첨부하지 않는다. [배포·bundle 사용법](RELEASE.md)
