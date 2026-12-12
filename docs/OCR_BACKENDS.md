# 로컬 OCR 선택과 호환성

Folio 앱의 새 검색은 **PP-OCRv5 모바일 검출기 + 한국어 인식기, MNN3.6.2 CPU, OpenCV5.1.0**을 사용한다. SDK는 `FolioOCR` 제품을 명시 추가할 때 사용하며 기존 기본값은 Apple이다. 저장 인용은 기록한 producer의 reader로 검사한다. [사용·범위](PDF_EVIDENCE.md) · [기존 인용의 명시 이관](OCR_CITATION_MIGRATION.md)

## 선택 근거

2026-11-29에 확인한 공식 자료와 고정 소스, Folio의 합성 자료 실행을 구별한다.

| 후보 | 확인한 특성 | 결정 |
| --- | --- | --- |
| Apple Vision revision3 `accurate` | 한국어/영어와 실제 인식 위치를 제공한다. Folio에서 ANEDriver 선택 뒤 E5RT precompiled operation 생성 Code13을 관찰했다. | 기존 reader와 SDK 기본값을 유지한다. 내부 오류 원인을 단정하지 않는다. |
| Tesseract5.5.5 `kor+eng` fast/best | fast PSM4+실제 렌더 DPI는 초기 한글/표를 읽었지만 확장 입력에서 한글·`c^2` 오독과 다단 병합이 있었다. 비교한 best PSM3/6/11도 초기 실패를 해결하지 못했다. | 제품에서 제외했다. 미실행 best PSM4 조합까지 실패했다고 주장하지 않는다. |
| PP-OCRv5 Korean mobile | 고정 ONNX 참조 뒤 실제 MNN 경로에서 한글 두 문장, 표18필드, 기본 수식 문자·두 열을 확인했다. 일반 OCR이며 LaTeX/표 의미 모델은 아니다. | 선택했다. 공개 점수와 Folio의 제한된 시험 결과를 구별한다. |
| PP-OCRv6 tiny/small | v3.7.0이 발표한 지원 언어에는 한국어가 포함되지 않는다. | 한국어 기본 인식기로 바꾸지 않는다. |
| OCRia/LiteParse·Docling·문서 VLM | OCR·레이아웃·수식 파싱의 범위와 모델/상업 사용 조건이 서로 다르다. Python/큰 parser 도입은 모바일 비용이 별도다. | 기본 검색에 추가하지 않는다. OCRia weights 조건을 LiteParse 소스 라이선스와 혼동하지 않는다. |

공식 출처: [Apple OCR](https://developer.apple.com/documentation/vision/vnrecognizetextrequest), [Tesseract5.5.5](https://github.com/tesseract-ocr/tesseract/releases/tag/5.5.5), [학습 데이터](https://tesseract-ocr.github.io/tessdoc/Data-Files.html), [PaddleOCR v3.7.0](https://github.com/PaddlePaddle/PaddleOCR/releases/tag/v3.7.0), [Korean v5 모델 카드](https://huggingface.co/PaddlePaddle/korean_PP-OCRv5_mobile_rec), [RapidOCR3.10.0](https://github.com/RapidAI/RapidOCR/releases/tag/v3.10.0), [OCRia 조건](https://huggingface.co/llamaindex/OCRia-nano-1), [Docling 수식 처리](https://docling-project.github.io/docling/usage/enrichments/#formula-understanding).

## 고정한 실행 경로

- Paddle 소스 `dab3fe35379033fdcb2d0e9572fac0b36c9a9ebf`의 resize·DB·crop·정렬·CTC를 차용했다. 모델 배포본은 RapidOCR의 ModelScope revision과 파일 SHA로 고정한다.
- MNN3.6.2 CPU Float32 한 스레드, OpenCV5.1.0 최소 core/flann/geometry/imgproc 모듈이다. Mac·iOS·Simulator arm64를 단일 XCFramework로 제공한다. Python·ORT·GPU·ANE·서비스·런타임 다운로드는 앱에 포함하지 않는다.
- 검출 type0 최대960, DB0.3/0.6·unclip1.5, 인식 높이48·최대 너비3,200·batch1이다. 검출 자원을 해제한 뒤 인식 세션을 만들며 호출 종료 후 모델을 보유하지 않는다.
- 단어 위치는 실제 CTC 활성 구간과 resize/padding·원근·회전의 역변환으로 얻는다. upstream의 글자 수 비례 fallback은 가져오지 않았다. OCR 관측을 정확한 글리프 경계 인증으로 표시하지 않는다.
- 모델·사전 SHA와 처리 정책을 producer에 연결하고 호출 때 바이트를 확인한다. OCR 출력과 기존 인용은 원래 읽기 정책으로 유지한다. 자동 개념·관계 제안은 이 결과를 원문 입력으로 넘기기 전에 별도로 검사한다.

## 자동 제안의 입력 품질

Folio는 PDF의 각 페이지를 읽은 뒤 모델 호출 전에 입력을 검사한다. 문자 손실을 표시하는 대체 문자 `�`가 들어간 구간과, 스캔에서 OCR 줄 점수가 0.85 미만인 부분과 겹치는 구간을 제외한다. 스캔 전용 페이지에는 통과한 글자나 숫자가 12개 이상 있어야 한다. 점수는 인식기의 신호이며 수치 자체가 정답 확률을 나타내지는 않는다. 표의 잘못된 행이나 텍스트 레이어의 사실 오류는 원문 근거 검토로 확인한다.

읽을 수 있는 페이지가 섞인 문서는 나머지 구간에서 제안을 계속 만든다. 제외된 페이지와 구간 수는 제안 화면에 표시되고 중단 후에도 보존된다. PDF 열기와 기존 인용의 재검사는 정본을 그대로 사용한다. [모델 입력 검사](../Vendor/KnowledgeKit/Sources/KnowledgeKitApple/WikiPDFSuggestionQuality.swift) · [OCR 오류와 형식 오류의 전파 연구](https://arxiv.org/abs/2412.02592) · [한국어를 포함한 전사 일치 연구](https://aclanthology.org/2026.findings-emnlp.1368/)

정본: [모델 출처·SHA](../Vendor/PaddleOCR/Resources/SOURCE.json), [런타임·빌드·어댑터 provenance](../Vendor/PaddleOCR/PROVENANCE.json), [재현 빌드](../Vendor/PaddleOCR/build-native.py), [고지](../Vendor/PaddleOCR/Licenses), [MNN3.6.2](https://github.com/alibaba/MNN/releases/tag/3.6.2), [OpenCV5.1.0](https://github.com/opencv/opencv/releases/tag/5.1.0).

## 비용과 검증의 의미

모델2개와 사전은18,226,763 bytes(17.38 MiB)다. 세 slice와 headers를 담은 XCFramework77,068,495 bytes는 배포 소스의 크기다. 앱은 필요한 slice를 링크한다. 모델 파일·정적 archive·설치 크기·실행 메모리를 서로 바꿔 쓰지 않는다.

앞선 대표 측정에서 Mac 추출0.423초, 재검사 포함 process peak171.59 MiB, iOS Simulator 추출1.289초/peak121.72 MiB였다. 테스트 호스트·PDF·allocator를 포함하며 실제 iPhone·장시간·전력 측정이 아니다. 임의의128 MiB 도입선을 만들거나 완화하지 않았다. MNN의 Collect는 이미 기본값이고 session 해제는 free로 연결되므로 효과 없는 옵션을 추가하지 않았다.

합성 자료의 한글·표18필드·기본 수식·두 열과 원문 위치를 확인했다. `F = mass * acceleration`은 `F = mass* acceleration`으로 공백이 달랐다. Korean 모델 카드의88.0은 line accuracy이며 CER·원문 위치·전체 문서 정확도가 아니다. 한국어 책 전체·손글씨·2D 수식의 정확도를 인증하지 않는다. [배포 검증 범위](RELEASE.md)

## Apple 경로

옛 revision·언어·래스터·producer는 유지한다. 성공적으로 재추출한 인용의 UTF-8·SHA·범위·좌표·ID를 정확히 대조하며 실패/빈 관측은 확인 불가로 구별한다. CPU 지정은 실제 ANE 실행을 막지 못해 제거했다. [preferBackgroundProcessing](https://developer.apple.com/documentation/vision/vnrequest/preferbackgroundprocessing)은 자원/시간 hint이며 Code13 해결 근거가 아니다.

기존 인용을 새 모델로 조용히 재검사하지 않는다. 사용자가 원문·위치를 대조하고 명시 승인한 경우에만 [별도 이관 기록](OCR_CITATION_MIGRATION.md)을 만든다. 원문·옛 인용·승인·복구 계약을 유지한다.

## 한계 해결책 재검토 · 2026-12-01

Apple의 현재 문서는 백그라운드 Neural Engine 접근에 `com.apple.developer.background-tasks.continued-processing.inference` 권한이 필요하다고 명시한다. 이는 추가로 확인할 실행 조건이며 Folio에서 관측한 Code13의 공통 원인이나 해결을 입증하지 않는다. 권한을 추가하면 기존 OCR이 고쳐진다고 가정하지 않았다. [Apple Background Inference](https://developer.apple.com/documentation/bundleresources/entitlements/com.apple.developer.background-tasks.continued-processing.inference), [macOS 27 변경 기록](https://developer.apple.com/documentation/macos-release-notes/macos-27-release-notes)

외부 앱에도 같은 E5RT 오류와 빈 결과 보고가 있지만, `.fast` 전환·재시도 제안은 Folio의 역사적 인용 재검사와 양립하지 않는다. 보고자의 원인 추정은 Apple의 수정 확인과 구별한다. Folio는 고정 CPU OCR의 새 근거와 기존 인용의 명시 이관을 유지하며, v0.5.1에서는 이전 저장 관측 뒤 첫 대조를 자동 준비해 한 단계를 줄였다. [원 보고](https://github.com/tisfeng/Easydict/issues/1376)

전용 수식 모델인 PP-FormulaNet 계열도 검토했다. 현재 공식 문서는 LaTeX/MathML 계열 출력을 설명하고 S 모델 저장 크기를 224 MB로 제시한다. 모델 크기·벤치마크 점수는 iPhone 메모리·한국어 책 전체·정확한 원문 글리프 위치의 보장이 아니다. Folio의 작은 CPU OCR에 그대로 넣거나 생성한 수식을 기존 인용으로 바꾸지 않았다. 현재는 원문 페이지·영역 확인을 유지하며 복잡한 2D 수식의 완전한 전사를 지원 완료로 표시하지 않는다. [공식 수식 모듈](https://www.paddleocr.ai/latest/en/version3.x/module_usage/formula_recognition.html), [공식 코드·모델 설명](https://github.com/PaddlePaddle/PaddleOCR/blob/main/docs/version3.x/module_usage/formula_recognition.en.md)
