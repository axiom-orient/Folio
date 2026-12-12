# Folio 한국어 스캔 정확도 연구와 검증 설계

2026-12-11 · 현재 Folio 작업 트리와 공개 원본 검토 · 제품 변경 전 설계

## 결정

PDF에서 제안을 만들기 전에 **본문의 읽기 순서와 표의 행·열 구조를 복원하고, 모델이 원문 구간 ID를 선택하게 한다.** KnowledgeKit은 제안의 채택, 근거 재확인, 지도, JSON-LD를 계속 소유한다. Folio의 한국어 PaddleOCR은 한글 전사와 위치 확인에 사용한다. 표와 저화질 영역에만 별도의 구조 인식과 재판독을 적용해서 오독을 줄인다. 재판독이 충돌하거나 구조가 불명확하면 그 근거와 함께 확인 대기 상태로 남긴다.

첫 비교 후보는 **기존 PaddleOCR + OpenCV 영역 분리 + Apple Vision 표 구조**다. 동일 문서에서 Apple Vision의 표 인식 가능성과 전면 적용의 한계를 모두 확인했다. Apple 경로가 실패하는 기기나 무테 표의 비교 후보로 PaddleOCR의 **SLANet_plus와 PP-DocLayoutV4**를 따로 평가한다. 전체 페이지를 파싱하는 PaddleOCR-VL-1.8과 OvisOCR3는 공개 문서의 데스크톱 대조군으로 사용한다. 후보 채택은 한국어 원문과 근거 좌표를 직접 비교한 결과로 결정한다. [Apple Vision](https://developer.apple.com/videos/play/wwdc2025/272/) · [PaddleOCR 표 구조](https://www.paddleocr.ai/latest/en/version3.x/module_usage/table_structure_recognition.html) · [PaddleOCR 레이아웃](https://www.paddleocr.ai/latest/en/version3.x/module_usage/layout_analysis.html) · [PaddleOCR-VL-1.8 기술 보고서](https://arxiv.org/abs/2612.04209) · [OvisOCR3 기술 보고서](https://arxiv.org/abs/2610.33066)

## 1. 지금 어디서 정확도가 떨어지는가

| 실패 단계 | 관찰 | 현재 경로 |
|---|---|---|
| 글자 판독 | 스캔의 ‘상담실’, ‘기타문의’에서 오독이 나왔다. 이 문자를 인용해도 OCR 재실행 결과가 같으면 현재 근거 검사를 통과할 수 있다. | OCR 어댑터가 글자·좌표를 반환하고, KnowledgeKit이 동일한 추출기의 UTF-8 범위·좌표·원본 개정 정보를 확인한다. [OCR 계약](../Vendor/KnowledgeKit/Sources/KnowledgeKitApple/WikiPDFOCRProvider.swift#L7) · [원문 재검사](../Vendor/KnowledgeKit/Sources/KnowledgeKitApple/WikiKnowledgeSources.swift#L180) |
| 읽기 순서와 표 | 4쪽의 개별 금액이 저장됐으나 어떤 항목의 현행값과 조정안인지 함께 전달되지 않았다. | `WikiPDFLayout`이 관측을 줄과 영역으로 묶는다. 표의 헤더 경로와 셀 주소는 별도 타입으로 남지 않고 영역의 전사가 개별 텍스트 블록으로 들어간다. [영역 그룹화](../Vendor/KnowledgeKit/Sources/KnowledgeKitApple/WikiPDFLayout.swift#L10) · [영역에서 텍스트 구성](../Vendor/KnowledgeKit/Sources/KnowledgeKitApple/WikiPDFExtraction.swift#L259) · [제안 입력 생성](../Vendor/KnowledgeKit/Sources/KnowledgeKitApple/WikiKnowledgeSources.swift#L136) |
| 관계 의미 | 기존 대조군의 일부 제안은 원문의 열거를 개념 간 관계로 해석했다. 수정 빌드에도 단독 숫자, 머리말, 오독된 이름이 섞였다. | 제안 검증은 인용의 위치와 두 이름의 포함 여부를 확인한다. 이 조건만으로 방향, 인과, 부정, 적용 대상을 증명할 수 없다. [모델 출력](../Sources/FolioCore/FolioOnDeviceKnowledgeSuggestions.swift#L65) · [제안 검증](../Vendor/KnowledgeKit/Sources/KnowledgeKitApple/WikiKnowledgeSuggestions.swift#L242) |
| 표의 값 표현 | 숫자를 단독 개념으로 만들면 근거는 열려도 어떤 값인지 지도에서 알기 어렵다. | 현재 자동 관계 제안은 두 개념에 연결된다. KnowledgeKit의 정식 주장 타입에는 인용된 `value`, `unit`, 복수 근거가 이미 있다. [자동 채택 경로](../Vendor/KnowledgeKit/Sources/KnowledgeKitApple/WikiKnowledgeSuggestionReview.swift#L90) · [주장 스키마](../Vendor/KnowledgeKit/Sources/KnowledgeKitApple/WikiKnowledgeAssertions.swift#L31) |

기존 비교의 공통 12개 구간에서 타당한 제안은 8/13에서 11/17로, 공백을 제외한 인쇄 원문 일치 인용은 11/13에서 14/17로 바뀌었다. 인용 일치율은 84.6%에서 82.4%로 낮아졌다. 표본이 작고 빌드마다 제안 목록도 달라 이 차이만으로 일반적인 품질 변화나 관계 재현율을 판단할 수 없다. 전체 실행의 425개도 생성 개수다. 총량을 정확도 지표에서 제외한다. [기존 판정표](/private/tmp/folio-real-scan.DtyKcy/accuracy.csv) · [기존 검증 기록](/private/tmp/folio-real-scan.DtyKcy/검증기록.md)

## 2. 같은 스캔에서 확인한 해법과 한계

경기도메모리 《이천소식》 제101호 4쪽을 1568×2288로 렌더링했다. macOS 27.0.1에서 `RecognizeDocumentsRequest(.revision1)`를 실행했다. API가 한국어 `ko`를 지원 언어로 반환했다. 요청에 한국어·영어를 명시하고 자동 언어 감지와 언어 교정을 껐다. 아래 시간은 한 호스트의 단회 관찰이다. 준비 상태에 따라 지연 편차가 있었으며 iPhone의 시간·메모리는 이 실험으로 확인할 수 없다. [공개 원본](https://memory.library.kr/files/original/efb8c74f669f0f102256e38bc9b5565c.pdf) · [Apple의 표 인식 예제](https://developer.apple.com/documentation/vision/recognize-tables-within-a-document)

| 입력 | 관찰 |
|---|---|
| 4쪽 전체 | 텍스트 줄 185개와 표 0개. 이 페이지에서 표 API를 전체 화면에 한 번 호출하면 요금표 구조를 놓친다. |
| 사람이 지정한 요금 안내 영역 | 표 두 개를 찾았다. 아래 표에서 ‘현행’과 ‘조정안’ 헤더 및 기본요금 4,000원·4,500원을 제 위치에 읽었다. 위 표에서 세 항목명을 읽었지만, 원본 왼쪽의 병합 셀과 상단 병합 머리글을 잘못 나눴다. |
| 약간 넓힌 요금 안내 영역 | 금액 표만 찾았다. 위 표의 항목명은 줄 전사에 남았으나 표로 연결되지 않았다. |
| 금액 표 중심 영역 | 금액 표 한 개를 찾았다. 한 열만 남긴 입력에서는 표 0개였다. |
| 좌표 지정 없이 선으로 후보 선택 | 임시 도구가 명암과 수평·수직선 교차만으로 후보 두 개를 찾았다. 하나는 사진을 잘못 골랐고 Vision은 여기서 표를 얻지 못했다. 다른 하나는 요금 안내 영역을 포함했고 Vision이 두 표와 금액 헤더의 올바른 순서를 복원했다. 이 실험에서는 표의 생산용 자동 검출이나 두 표 사이의 관계 추출까지 구현하지 않았다. |
| 호출 시간 | 새 프로세스의 첫 요청은 약 29~37초였다. 첫 요청 뒤의 영역 호출은 약 0.11~2.84초였다. 자동 선택한 요금표 영역은 준비 이후 0.47초에 인식했다. 준비 비용과 영역 호출을 분리해 측정해야 한다. |

원본에서 항목명 표는 금액 표 **위**에 있다. 같은 주황색 안내 상자 안에 항목 행 세 개와 현행·조정안 값 행 세 개가 있다. 상자와 순서가 두 표의 대응을 검토할 단서다. 검토 화면은 **기본요금 4,000원 → 4,500원**과 함께 두 표의 실제 위치를 보여주고, 사용자가 항목 연결을 확인할 때 저장한다. 날짜와 단위도 실제 인용으로 연결한다. 단위가 항목 의미와 맞지 않으면 원문을 그대로 표시하고 확인을 기다린다. [원문 요금 안내 영역](/private/tmp/folio-accuracy-research.unPLm7/fare-panel.png) · [처음 실행 로그](/private/tmp/folio-accuracy-research.unPLm7/vision-probe.log) · [영역 변형과 좌표 로그](/private/tmp/folio-accuracy-research.unPLm7/vision-alignment.log) · [자동 선택한 영역](/private/tmp/folio-accuracy-research.unPLm7/icheon-page4-grid-2.png) · [자동 영역 인식 로그](/private/tmp/folio-accuracy-research.unPLm7/vision-auto-grid.log)

## 3. 문헌과 도구 검토

### 한국어·저화질 데이터

- **KDoc-OCRBench-V2**는 한국어 공공문서 849쪽과 사람이 검토한 테스트 56,197개를 제공한다. 표 관련 49,115개에는 셀 값, 이웃 셀, 위·왼쪽 머리글 확인이 포함된다. Folio의 값·헤더 연결 평가에 가장 직접적인 공개 자료다. 선별한 스캔 문서는 이미지 전용 여부와 원본 이용 조건을 확인한다. 공식 테스트의 허용 오차를 따르는 점수와 금액·부호·단위를 정확히 비교한 점수를 함께 기록한다. [데이터 카드와 평가 규격](https://huggingface.co/datasets/ONTHEIT/KDoc-OCRBench-V2)
- **KoOCR-Bench v2.0c**는 공시표·관보·수능·통계 등을 포함하며 공개 877쪽과 비공개 193쪽을 구분한다. 문서 유형별 결과에 활용한다. **MDPBench** 2026-12 개정판은 한국어를 포함한 17개 언어에서 디지털 문서와 촬영 문서를 비교한다. 한국어 하위집합과 촬영·디지털 점수를 분리하고 공개 split과 scorer 버전을 고정한다. [KoOCR-Bench](https://huggingface.co/datasets/schift-io/koocr-bench-v2) · [MDPBench v2](https://arxiv.org/html/2603.28130v2)
- **OmniDocBench**는 읽기 순서·텍스트·표 평가를 각각 제공한다. **Real5-OmniDocBench**는 기울어짐, 뒤틀림, 스캔, 조명, 화면 촬영을 다룬다. **ParseBench**는 표 구조, 정확한 값, 시각 근거를 확인하기 때문에 Folio의 검증 항목을 설계할 때 참고할 수 있다. 이들 종합 점수로 한국어 저화질 셀이나 관계 정확도를 추정하지 않는다. [OmniDocBench](https://github.com/opendatalab/OmniDocBench) · [Real5 소개 논문](https://arxiv.org/abs/2601.21957) · [ParseBench](https://arxiv.org/abs/2604.08538)

### 배치와 전사

| 후보 | 쓰임과 판단 |
|---|---|
| **OpenCV 선 검출 + 기존 PaddleOCR** | 선이 있는 표와 다단 구획의 가장 작은 로컬 후보. 수평·수직선, 여백, 교차점과 기존 OCR 박스를 조합해 영역을 찾는다. 그림 테두리, 무테 표, 기울어진 표를 검증 세트에서 따로 본다. Folio가 쓰는 OpenCV 모듈을 재사용한다. [OpenCV 공식 선 추출 예제](https://docs.opencv.org/4.x/dd/dd7/tutorial_morph_lines_detection.html) · [Folio OCR 백엔드](OCR_BACKENDS.md) |
| **Apple Vision `RecognizeDocumentsRequest`** | OS 내장으로 셀의 행·열 범위와 위치를 얻을 수 있다. Mac 원본 실험에서 가능성을 확인했다. 한국어에서는 Word API 지원이 제한되고 실제 병합 셀 오류가 있었다. 셀·줄 좌표를 사용하고 본문 문자 범위를 추정해서 채우지 않는다. iOS 시뮬레이터와 실기기, 기존 Apple OCR 장애와의 관계는 별도 검증 항목이다. [Apple 문서 읽기 세션](https://developer.apple.com/videos/play/wwdc2025/272/) · [SDK API](https://developer.apple.com/documentation/vision/recognizedocumentsrequest) |
| **PaddleOCR SLANet_plus / SLANeXt, PP-DocLayoutV4** | 작은 표 구조 모델부터 비교하고, 선 유무나 병합 셀에서 개선이 확인될 때 분류기·구조 모델을 늘린다. V4는 사각형, 읽기 순서와 페이지 기하를 함께 예측하는 영역 검출 후보로 분리한다. Folio의 MNN/Core ML 호환, 좌표 재현, 메모리, 모델별 배포 조건을 실제 후보 파일로 확인한다. [모듈 설명](https://www.paddleocr.ai/latest/en/version3.x/module_usage/table_structure_recognition.html) · [표 파이프라인 문서](https://www.paddleocr.ai/v3.5.0/en/version3.x/pipeline_usage/table_recognition_v2.html) · [PaddleOCR 3.8 릴리스](https://github.com/PaddlePaddle/PaddleOCR/releases/tag/v3.8.0) |
| **Table Transformer, Docling/TableFormer** | 재현 가능한 데스크톱 구조 대조군. Table Transformer의 GriTS로 구조·박스·내용의 오류를 구분한다. Docling의 문서 모델은 읽기 순서, 계층, 표와 출처를 구조화한 설계 참고다. 학술 PDF를 중심으로 학습한 모델의 한국어 옛 신문 성능과 Python 파이프라인의 iOS 이식 비용은 별도로 남는다. [Table Transformer·GriTS](https://github.com/microsoft/table-transformer) · [Docling 문서 모델](https://docling-project.github.io/docling/concepts/docling_document/) |
| **PaddleOCR-VL-1.8, OvisOCR3, GLM-OCR** | 공개 자료에서 동일한 오프라인 입력을 비교할 후보. 2026-12-03 공개된 PaddleOCR 3.8의 VL-1.8은 0.9B로 제작사 보고에서 OmniDocBench v1.6 97.44, MDPBench 91.02를 기록했다. OvisOCR3와 비교할 때 사용 split·버전·전처리를 고정한다. PaddleOCR-VL에는 Apple Silicon 로컬 가이드가 있으며 문서의 MLX 서비스 예시는 1.6이다. GLM-OCR도 Apple Silicon MLX 가이드가 있다. 이 연구에서 세 모델의 Folio 실기기 도입 조건은 확인되지 않았다. [VL-1.8 보고서](https://arxiv.org/abs/2612.04209) · [PaddleOCR-VL Mac 가이드](https://www.paddleocr.ai/main/en/version3.x/pipeline_usage/PaddleOCR-VL-Apple-Silicon.html) · [OvisOCR3 보고서](https://arxiv.org/abs/2610.33066) · [GLM-OCR 보고서](https://arxiv.org/abs/2603.10910) · [GLM-OCR MLX 가이드](https://github.com/zai-org/GLM-OCR/tree/main/examples/mlx-deploy) |
| **kordoc와 Mistral OCR 4** | kordoc은 한국 공문서에 특화한 외부 대조군 후보다. 전사 점수 외에 셀 좌표와 읽기 순서를 확인한다. Mistral OCR 4는 단락 단위 위치와 표 출력을 제공해 공개 문서 비교에 쓸 수 있다. 개인 문서의 기본 처리 경로는 기기 내부에서 유지한다. [kordoc 구현과 자체 벤치마크](https://github.com/chrisryugj/kordoc/blob/main/docs/benchmarks-en.md) · [Mistral OCR 4 문서](https://docs.mistral.ai/resources/release-notes/2026-06-23-ocr-4-and-block-extraction-api) |

**FaithC4** 연구는 한글을 포함한 문서에서 비슷한 글자나 철자가 바뀌었을 때 VLM이 실제 인쇄를 읽는 대신 그럴듯한 단어로 고치는 현상을 비교했다. **OHRBench**는 문자 오류와 형식 오류가 후속 질의에 전파된다는 점을 별도로 측정했다. Folio에서는 표시용 정규화와 실제 인용을 분리하고, 독립 인식기나 이미지 재판독의 일치를 신뢰 신호로 사용한다. 같은 엔진을 두 번 실행해 일치해도 원문의 정답으로 간주하지 않는다. [FaithC4 연구](https://aclanthology.org/2026.findings-emnlp.1368/) · [OHRBench, ICCV 2025](https://github.com/opendatalab/OHR-Bench)

2026년 **TableSeq**는 셀 위치·내용·구조를 함께 생성하며, **SPRINT**는 행과 열 수로 구조 예측을 제한하고 다중 문자권 표에서 시험한다. 두 연구는 셀 주소와 위치를 함께 검사해야 한다는 근거를 준다. Folio에서는 현행 OCR과 구조 인식을 따로 비교할 수 있게 유지하고, 좁은 표 대조에서 입증된 모델만 도입한다. [TableSeq](https://arxiv.org/abs/2604.16070) · [SPRINT](https://arxiv.org/abs/2503.11932)

### 관계와 근거

**DREEAM**은 문서 관계 추출에 증거 문장을 활용한다. **HistRED**는 한국어 번역문과 한문 원문에 관계를 표시해 지시어·문서 단위 관계 시험을 설계하는 데 도움이 된다. **ALCE**는 인용의 정확성과 필요한 근거가 모두 붙었는지의 완전성을 별도로 본다. Folio는 텍스트 관계에서 원문의 한 문장 또는 서로 연결되는 근거 범위를 요구하고, 단순 열거·업무 조건 누락·주어와 목적어 뒤집기를 별도의 음성 예제로 평가한다. 한국어 NLI는 ‘지지 / 반박 / 정보 부족’을 분류하는 재검사 후보로 둔다. KLUE·KorNLI 성적만으로 손상된 스캔이나 표의 검증기로 채택하지 않는다. [DREEAM](https://aclanthology.org/2023.eacl-main.145/) · [HistRED](https://aclanthology.org/2023.acl-long.180/) · [ALCE](https://aclanthology.org/2023.emnlp-main.398/) · [KLUE](https://arxiv.org/abs/2105.09680) · [KorNLI](https://aclanthology.org/2020.findings-emnlp.39/)

## 4. 구현 순서와 데이터 계약

### 1. 표와 문단을 유지한 채 근거 후보를 만든다

- 페이지의 모든 OCR 박스를 보유한 채, 표 또는 본문 열을 서로 다른 영역으로 구분한다. 시각적 구획, 여백, 반복 선으로 위치 후보를 찾고 실제 PDF 좌표로 역변환한다. 표 영역을 찾지 못한 페이지는 복구 처리에 넘긴다. 사람이 잡은 좌표는 제101호의 회귀 정답으로만 보관한다.
- 표는 표 ID, 행·열 주소와 병합 범위, 해당 행 제목 및 열 머리글, 전사된 원문, 페이지 좌표를 가진다. 본문은 열·문단·읽기 순서를 유지한다. 모델 입력에서는 표에 열 제목을 포함한 행 묶음을 쓰고, 다단 본문에서는 서로 다른 기사를 한 블록으로 합치지 않는다. 단락·표가 서로 다른 페이지로 넘어가는 경우 초기에는 사람이 연결을 확인한다.
- 선이 뚜렷하고 좌표가 일치하는 영역은 OpenCV와 OCR 박스로 표를 구성한다. 복잡한 후보 영역만 Apple Vision이나 비교에서 선택한 표 인식기에 전달한다. 셀 내용에 기존 한국어 OCR 박스를 연결하고, 박스가 셀을 넘거나 두 후보의 값이 다르면 판독을 보류한다.
- 작은 글씨·낮은 판독 신호·형식 이상이 있는 부분은 원본 이미지에서 다시 잘라 판독한다. 현행 검출기가 전체 페이지의 긴 변을 960픽셀 이하로 축소하는 경로와, 표·문단을 잘라 실제 원본 픽셀을 더 많이 쓰는 경로를 비교한다. 기울기 교정, 대비 보정, 이진화는 옅은 배경색이나 가는 획·점·쉼표를 없앨 수 있다. 원본과 전처리 후보를 같은 위치에서 비교하고 판독이 불가능한 부분은 보류한다. [Folio 검출 설정](../Vendor/PaddleOCR/Swift/FolioPaddleOCR.swift#L17) · [OCR 전처리 공식 참고](https://tesseract-ocr.github.io/tessdoc/ImproveQuality.html)

### 2. 모델은 위치가 확인된 근거를 선택한다

- 앱이 문장·셀·이름 후보에 원문 개정과 좌표에 연결된 ID를 부여한다. Foundation Models에는 관계의 양쪽 개념 ID, predicate, 방향, 부정·조건, 근거 ID를 반환하게 한다. 앱이 원문 바이트에서 인용문을 복원한다. 이름을 정규화하거나 별칭을 보여줄 때도 실제 인용은 그대로 보존한다. 이름의 문자열 경계와 중복된 후보의 출현 위치도 검증한다. [Apple 구조화 출력](https://developer.apple.com/documentation/foundationmodels/generating-swift-data-structures-with-guided-generation)
- 첫 구현에서는 원문 표현이 명확한 관계부터 검사한다. 정의·분류의 방향을 입증하는 표현, 부정·시점·조건의 근거, 수치와 단위의 셀 주소를 각각 확인한다. 모델이 반환한 조건의 개수만 확인해서는 조건 누락을 잡을 수 없다. 조건·부정 표시가 원문 구간에 있는데 출력에 해당 역할이 없으면 재검토 목록으로 보낸다. 같은 목록에 있는 두 이름이나 제목·내용의 근접성만으로 관계를 확정하지 않는다.
- 값 주장은 현재 KnowledgeKit의 `value`와 `unit` 경로를 활용한다. 현행 요금과 조정안은 각각의 출처를 가진 값으로 제시하고, 변경을 표현하려면 두 값과 머리글·항목명, 해당되는 시행 조건을 모두 근거 묶음에 붙인다. 변환한 숫자는 비교용으로만 사용한다. 인용의 ‘원’, 쉼표, 부호와 소수점은 그대로 읽어 저장한다. 표 범위 안의 모든 값을 한 긴 인용문으로 합성하지 않는다.
- 후보의 일부만 불명확하면 위치가 확인된 근거와 이유를 보여주고 사용자가 원문을 확인할 수 있게 한다. 기본 검토 목록의 정밀도와 보류를 포함한 재현율을 함께 측정한다. 임계값은 개발 세트의 오류·커버리지 곡선으로 정한다. OCR confidence나 두 모델의 일치만으로 ‘정확도 99%’ 같은 확률을 표시하지 않는다. [SelectiveNet과 risk–coverage](https://proceedings.mlr.press/v97/geifman19a.html) · [문서 추출 신뢰도 ConfBench](https://arxiv.org/abs/2608.01792)

### 3. 채택과 기존 근거의 재현성을 지킨다

- 원본 해시·개정, 페이지, 사각형 또는 범위, 읽기 방식과 버전, 각 근거 ID를 남긴다. 구조 분석기와 재판독 설정이 바뀌면 새 후보를 만든다. 사용자가 채택한 구 인용은 해당 생산자의 reader를 통해 계속 다시 읽는다. OCR을 새로 실행했다고 구 인용의 텍스트와 위치를 고치지 않는다.
- 기존 단일 근거는 한 원소 목록으로 읽을 수 있게 한다. 새 제안의 모든 근거는 저장 직전에 다시 검증한다. 표의 두 값을 서로 다른 셀로 강조하고, 주장에는 각각의 위치와 역할을 연결한다. 손상된 근거 중 하나라도 빠지면 새 채택을 중지하고 남은 근거는 화면에 보인다. 지도에는 기존 채택 흐름을 거친 주장만 나온다. [제안 채택과 증거 재확인](../Vendor/KnowledgeKit/Sources/KnowledgeKitApple/WikiKnowledgeSuggestionReview.swift#L14) · [기존 OCR 인용 이관](OCR_CITATION_MIGRATION.md)
- 작업 중단은 페이지·영역 체크포인트, 원본 개정, OCR/구조 정책 해시로 복구한다. 같은 원문의 동일한 후보 ID를 다시 저장하지 않는다. 모델이나 레이아웃이 바뀐 경우 검증되지 않은 캐시는 재생성하고 사용자 채택 상태와 분리한다. JSON-LD에서는 모든 참조 ID를 해석할 수 있어야 하고 위치가 다른 인용은 별도로 유지한다. RDFLib와 Oxigraph에서 정상·근거 삭제·충돌·부정·조건 사례를 재검증한다. [현재 체크포인트](../Vendor/KnowledgeKit/Sources/KnowledgeKitApple/WikiKnowledgeSuggestions.swift#L149) · [JSON-LD 내보내기](../Vendor/KnowledgeKit/Sources/KnowledgeKitApple/WikiKnowledgeGraphExport.swift#L28) · [검증 도구](../Tools/verify_knowledge_jsonld.py)

## 5. 이 방법이 실제로 더 정확한지 판정하는 방법

### 자료와 비교군

1. 공개 PDF에서 한국어 실제 스캔, 디지털 PDF, 텍스트·OCR 혼합 페이지, 다단 신문, 선 있는 표와 무테 표, 병합 셀, 혼합 한자·영문·수치를 뽑는다. 한국어 노트는 함께 검증하되 PDF 점수와 별도로 기록한다. 《이천소식》 제101호는 이미 알고 있는 원인 회귀용으로 둔다. 새 문서와 다른 양식은 최종 검증에 남겨둔다.
2. 첫 검증 규모는 서로 다른 문서 40~60개, 120~180쪽을 목표로 한다. 유사 판본·신문 호·서식은 그룹 단위로 개발/최종 검증에 배정해 누수를 막는다. OCR 텍스트·읽기 순서·셀 주소·값과 단위는 정답을 작성한다. 관계 정답은 주어, 관계, 목적어 또는 값, 방향·부정·조건, 필요한 모든 원문 위치를 담는다. 불명확한 원문과 없는 값, 열거에서 유추한 관계도 음성 또는 판독 불가로 남긴다. 문서별 독립적인 이중 판독 뒤 불일치를 합의한다.
3. 같은 원본과 구간에서 **현행 → 레이아웃만 변경 → 선택적 재판독 추가 → 근거 ID·의미 검증 추가**를 순서대로 비교한다. Apple Vision 컷과 SLANet 계열은 동일 crop을 받아 비교한다. 데스크톱 VLM 결과는 비교 행에 추가하되, Folio 후보가 같은 원문 좌표에서 실제 두 값을 다시 확인할 수 있는지 따로 검사한다. 원문 이미지와 각 모델 결과를 판정자에게 보여줄 때 모델명과 빌드명을 가린다.

### 1차 지표와 도입 기준

| 지표 | 측정 방법 및 초기 도입 기준안 |
|---|---|
| 원문 근거 정확도 | 원본에서 해당 위치의 글자와 기호가 일치한 인용 / 기본 검토 목록의 인용. 글자 오차율(CER)과 원문 위치 일치도 병기. 원형 그대로의 정확 일치와 공백만 허용한 참고 점수를 함께 낸다. |
| 표 품질 | 셀 내용 정확 일치, 행·열 머리글 연결 정확도, 병합 셀, GriTS 구조/위치/내용을 분리한다. 값·단위·부호·셀 주소 가운데 하나가 틀리면 핵심 표 사실 오류로 센다. |
| 관계 정밀도와 재현율 | 주어·관계·목적어 또는 값·방향·조건·근거를 모두 확인한 정확 관계 / 기본 검토 후보. 정답 전체 중 찾은 비율과 보류 상태의 비율도 함께 공개한다. 실제 지식 지도를 잘못 바꾸는 오류를 줄이는 최우선 지표다. |
| 초기 도입 기준안 | 기본 검토 목록에서 관계 정밀도와 인용 정확 일치율 각각 95% 이상을 목표로 한다. 문서 단위로 짝지어 재표집한 95% 신뢰구간의 하한은 각각 90% 이상을 목표로 한다. 후보와 관계 정답 각각 200개를 확보하고, 문서 유형별 건수도 기록한다. 기본 목록의 관계 재현율 하락 폭은 현행 대비 5%p 미만을 목표로 한다. 방향 역전, 금액·단위 변경, 부정·필수 조건 누락 같은 핵심 오제안은 고정 회귀 사례에서 0건을 요구한다. |
| 성능과 복구 | 차가운 첫 모델 호출과 준비 후 호출을 분리하고 페이지 유형별 p50/p95, 전체 시간, 페이지당 재판독 수, 최대 물리 메모리, 처리 범위, 앱 종료 후 재개와 중복 수를 측정한다. 시뮬레이터와 기기 자료를 따로 표시한다. |

정밀도와 함께 기본 목록과 보류 목록에서 찾은 정답 수도 보고한다. 표 숫자가 맞아도 행 제목이나 열 헤더가 틀리면 그 표 관계는 실패다. 표본이 작으면 전체 점수와 함께 문서 유형별 건수를 남긴다.

| 필수 회귀 입력 | 관찰할 결과 |
|---|---|
| 제101호 4쪽과 양옆을 더 포함한 동일 영역 | 서로 다른 두 표에서 실제 값과 머리글 위치가 유지된다. 항목 연결이 확인된 경우에만 변경 주장을 저장한다. |
| 두 행에서 같은 금액 반복, 열 머리글 유실, 병합 범위 충돌 | 값에 해당하는 정확한 셀을 찾는다. 머리글이나 행 경로가 불명확하면 해당 사실을 보류한다. |
| 두 단에서 같은 이름 반복, 문장 속 부정·예외, 단순 열거 | 실제 문단·문장으로 되돌아간다. 관계의 방향과 조건을 보존한다. 열거에서는 관계가 생성되지 않는다. |
| 다른 원본 개정으로 교체한 뒤 중단된 작업 재개 | 새 제안은 새 개정에서 다시 계산된다. 이전 개정의 기존 근거는 변경 상태로 표시된다. 다른 개정의 일부 셀과 합쳐 저장되지 않는다. |

## 구현 우선순위

**첫 단계는 자동으로 표 영역을 잡고 원문 좌표와 함께 행·열을 복원하는 것**이다. 이 단계에서 1개 구간의 오류를 더 잘 읽는지와, 여러 구간을 엉뚱하게 연결하는지 구별할 수 있다. 제101호에서는 요금 안내 패널을 좌표 하드코딩 없이 찾고, 현행·조정안 셀 좌표로 실제 값을 다시 열며, 위아래 두 표의 항목 연결을 사용자가 확인하는 것이 첫 인수 기준이다. 다음 단계에서 같은 구조화 입력으로 개념·관계 근거 ID와 로컬 재검사를 적용한다. 동일한 원문·위치에 대한 오류 유형별 비교에서 통과한 구성만 기본 검토 흐름에 넣는다.

이 문서의 후보 비교와 인수 기준은 구현 설계다. 직접 실행 증거는 같은 스캔에 대한 Mac Vision 및 선 검출 실험과 앞선 Folio 시뮬레이터 검증이다. 여러 문서에 대한 자동 검출·관계 정확도, 비교용 문서 VLM, iPhone 실기기 성능은 후속 비교에 남아 있다.

## 첫 구현 · 표 근거 검토

12월 초 공개된 PaddleOCR-VL-1.8은 페이지에서 먼저 위치와 읽기 순서를 정하고, 이후 잘라낸 영역을 인식한다. 2026년 EMNLP Industry의 문서 1,114개 비교 연구는 실문서와 합성 문서의 정확도 차이를 보여주고 오추출과 누락을 따로 점수화했다. Folio의 첫 구현은 영역과 전사를 분리하고, 두 판독이 합의하는 셀과 화면에서 다시 확인할 셀을 구분한다. [PaddleOCR-VL-1.8](https://arxiv.org/html/2612.04209v1) · [EMNLP Industry 2026 문서 추출 비교](https://aclanthology.org/2026.emnlp-industry.56/) · [MDPBench 2026-12-04 개정판](https://arxiv.org/html/2603.28130v2)

PDF의 **개념·관계 제안 → 표 근거 검토**에서 페이지를 지정한다. 선의 교차로 만든 영역 후보를 Apple Vision으로 읽고, 기존 OCR이 같은 위치에서 공백을 제외한 동일한 글자·숫자·기호를 읽었을 때만 기존 방식의 인용을 연결한다. 일치하지 않는 셀도 원문에서 위치를 확인할 수 있다. 같은 행의 확인된 인용을 기존 주장 편집기에 함께 넣고, 사용자가 내용을 작성해 저장한다. 저장된 주장은 인용별 위치를 유지한다. 서로 다른 표 사이의 행 대응은 원문에서 검토해야 한다. [표 영역 검출](../Vendor/KnowledgeKit/Sources/KnowledgeKitApple/WikiPDFRuledTableRegions.swift) · [두 판독의 문자·위치 대조](../Vendor/KnowledgeKit/Sources/KnowledgeKitApple/WikiKnowledgePDFTables.swift) · [표 검토 화면](../Sources/FolioUI/FolioKnowledgePDFTablesView.swift)

Folio의 Mac 검증에서 제101호 4쪽의 표 두 개를 찾았다. 인식된 셀 15개 중 10개에 기존 OCR 인용을 연결했다. ‘현행’과 ‘조정안’에는 원문 확인 표시가 남았다. iPhone 시뮬레이터에서 4,500원 셀로 원본 4쪽을 다시 열고, 같은 행의 두 인용을 연결한 주장을 저장했다. 저장 파일에는 서로 다른 두 인용 ID와 같은 원본 4쪽 위치, 정확한 문자열 4,000원과 4,500원이 들어 있었다. 이 결과의 범위는 한 페이지이며, 무테 표나 여러 문서의 재현율은 별도의 검증이 필요하다. 실행 로그와 화면·저장 검증 자료는 로컬 검증 기록에 별도로 보관한다.
