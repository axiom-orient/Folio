# Runo + Folio 개인 지식 서비스 구현 계획

2026-12-25 · [제품 방향과 연구 근거](FOLIO_PERSONAL_KNOWLEDGE_SERVICE_DIRECTION.md) · Folio 345dedc, Runo cbcd850 이후 로컬 변경 포함

**개인 지식의 기본 저장소는 Folio다.** Runo는 이미 연결된 계정과 실행 환경을 제공한다. 새 질문을 처리하기 위해 같은 자료를 다른 저장소에 복제하거나 계정을 다시 등록하지 않는다.

**2026-12-25에 기록한 이전 판정** · 독립 Folio와 Runo를 iPhone 15에 설치했다. [Runo 일반 입력창](#일반-입력창-검증)의 화살표 한 번으로 기존 ChatGPT 연결의 답변과 직접 인용을 확인했다. 별도 앱의 직접 로그인과 자연 만료 후 갱신, 출시 성능은 미검증이다.

## Folio 독립 개선 순서 · 2026-12-26

아래 표는 구현 기준이다. 원문은 자료함이, 미결 작업은 기존 복구 저장소가, 검색과 추론 규칙은 각 SDK 모듈이 계속 맡는다. 모델과 기기 제어를 코어에 추가하지 않는다.

| 순서 | 사용자가 판단할 일 | Folio가 맡을 일 | 인수 조건 |
|---|---|---|---|
| F1 | 결과 확인과 의도적 새 노트 저장 구분 | 원문 쓰기 전 제출 ID 보존, 재진입 시 이전 노트 조회 | 영수증 유실 직후 앱 상태를 다시 만들어도 같은 요청으로 노트 1개 유지 |
| F2 | 현재 판단, 이전 이유와 정정 충돌 검토 | 정정 계보·판본·확인 범위를 조회와 도구에 전달 | 이전 판단과 충돌을 현재 결론으로 제시하지 않는다. 이전 이유는 열 수 있다. |
| F3 | 직접 쓴 생각과 자료 근거 구분 | 같은 검색어로 내 생각 찾기를 이어 주고 사실과 계획을 분리 | 14시 입장 기준과 15시 개인 계획을 각각 다시 읽는다. 자동 인용 0개 |
| F4 | 제안 하나씩 승인·거절·유보 | 원문과 변경점을 먼저 보여 주고 세부 입력은 필요할 때만 연다 | 거절·유보 시 지식 쓰기 0건, 승인한 대상이 바뀌면 적용 0건 |
| F5 | 허용할 자료와 모델 선택 | 독립 실행과 선택 연동에서 같은 원문·판본 검사를 사용 | Runo 없이 조회·편집·추론 가능. 기기 전환 뒤 늦은 응답이 보이지 않는다. |

### 현재 구현과 사용자 판단

한 화면에서 **제안 하나 → 원문과 위치 → 보류·거절·승인**으로 판단한다. 수정은 별도로 펼친다. 저장할 종류와 조건, 관계 방향이나 새 관계 정의가 있으면 결정 전에 표시한다. 원문이나 연결이 바뀌면 저장 동작을 거두고 목록으로 돌아간다.

| 판단 | 사용자에게 보이는 결과 | Folio가 지키는 조건 |
|---|---|---|
| 보류 | 같은 제안을 다시 검토할 수 있다. | 제안 상태를 바꾸지 않는다. 지식 기록을 쓰지 않는다. |
| 거절 | 검토 목록에서 사라진다. | 제안 검토 기록만 거절로 남긴다. 원문과 개념에 쓰지 않는다. |
| 승인 | 확인한 개념, 주장 또는 관계를 반영한다. | 인용, 출처, 주어·목적어의 판본을 확인하고 원래 요청의 반영 결과를 다시 읽는다. |
| 직접 기록 | 원문에서 확인한 조건과 내 계획을 따로 읽는다. | 인용문에 없던 시간이나 수치를 근거에 추가하지 않는다. 별도 생각은 빈 입력에서 시작한다. |
| 근거 없음 | 같은 검색어로 내 생각과 지식을 찾는다. | 기존 개념 필터를 풀고 현재 창의 지식 목록을 연다. 개인 생각을 자동 인용·전송하지 않는다. |
| 결과 미확정 | 이전 저장을 먼저 확인한다. | 제출 ID를 보존한다. 단순히 응답이 없었다는 이유로 새 노트를 만들지 않는다. |

- [저장 경로](../Sources/FolioUI/WikiAppModel+Knowledge.swift)와 [복구 저장소](../Sources/FolioUI/FolioDraftStore.swift)는 노트와 개념·주장에 같은 제출 순서를 적용한다. 이전 결과 확인과 복구 기록 제거가 끝난 후에만 같은 질문을 다시 저장할 수 있다.
- [조회](../Vendor/KnowledgeKit/Sources/KnowledgeKitApple/WikiKnowledgeContext.swift)와 [검토 상태](../Vendor/KnowledgeKit/Sources/KnowledgeKitApple/WikiKnowledgeGraphQuery.swift)는 기존 기록을 보존한다. 채택 이력은 `claims`, 이번에 사용할 수 있는 직접 판단은 `currentClaims`로 분리한다. `unquoted`는 원문 없이 작성한 생각이다. 도구의 `reviewState`와 `revises`로 이전 판단, 갈라진 정정안과 현재 근거를 구분한다. 일부 범위만 확인했다면 현재 판정으로 승격하지 않는다.
- [추천 검토](../Sources/FolioUI/FolioKnowledgeSuggestionsView.swift), [주장 작성](../Sources/FolioUI/FolioKnowledgeAssertionView.swift), [지식 검색](../Sources/FolioUI/FolioKnowledgeQueryView.swift)과 [창 상태](../Sources/FolioUI/WikiWindowState.swift)를 분리한다. [선택 문서 열기](../Sources/FolioUI/FolioEditorAction.swift)는 현재 창이 발급한 선택만 받고 원문을 바꾸지 않는다.
- [자료 질문](../Sources/FolioUI/FolioChat.swift)은 미리 본 한 구절을 처리한다. 검색과 창 선택을 새로 받거나 대화를 지우면 이전 결과가 새 초안으로 돌아오지 않는다. 실행 호스트는 [접근 권한](../Sources/FolioUI/FolioAppCommandSource.swift)을 받아 사용하고, 자료함 교체 시 이를 먼저 철회하고 이미 시작한 작업의 종료를 기다린다.

### 독립성과 연결 범위

Folio SDK와 기본 앱의 수동 검색·원문·편집·판단은 Runo가 없어도 동작한다. Runo의 Mac 앱은 사용자가 고른 자료함 하나에서, iPhone 앱은 자기 앱에서 열어 둔 자료함에서만 작업한다. 설치된 두 앱의 개인 저장소를 자동으로 합치지 않는다. 자료함을 연결해도 에이전트가 임의로 지식을 승인하거나 덮어쓸 수 없다.

[조회 수명 시험](../Tests/FolioUITests/ReadingLifetimeTests.swift) · [실제 검토 화면 시험](../Tests/FolioUITests/NativeReviewTests.swift) · [저장·편집기 시험](../Tests/FolioUITests/KnowledgeNoteTests.swift) · [현재 근거와 이력 시험](../Tests/FolioKnowledgeTests/KnowledgeLookupTests.swift) · [실행 판정](EVIDENCE_VERIFICATION.md)

## 사용자 흐름

1. [Runo](../../runo/Apps/Runo/RunoApp.swift)는 대화와 작업을 위한 [입력창](../../runo/UI/Chat/Sources/RunoChatUI/RunoView.swift) 하나로 시작한다. 자료함이 비어 있으면 기존 대화를 사용한다. 자료가 있으면 새 질문의 책 버튼이 켜진다. 이 상태에서는 Folio가 먼저 로컬에서 검색한다. 검색 실패를 일반 대화로 넘기지 않는다. 책 버튼을 끄면 자료를 사용하지 않는 대화로 돌아간다.
2. [FolioChat](../Sources/FolioUI/FolioChat.swift)은 타이핑이 잠시 멈추면 로컬에서 검색한다. 입력창 위에는 원문에서 그대로 발췌한 두 줄만 보인다. 탭하면 원문을 확인할 수 있고 후보가 여럿이면 다른 한 구절을 고를 수 있다. 질문이 바뀌면 예전 결과로 보낼 수 없다.
3. Runo의 전송 화살표를 한 번 누르면 설정에서 선택한 모델이 질문과 해당 구절 하나를 처리한다. ChatGPT는 기존 Runo 계정과 모델 연결을 사용한다. 제목·경로·자료함 ID·대화 이력을 별도 필드로 보내지 않는다. 본문 속 정보는 그대로 포함된다. 답변은 같은 대화에 표시하며 인용을 누르면 원문을 연다.
4. 기기 모델을 선택하면 연결된 기기 모델이 처리한다. 사용할 수 없는 모델을 다른 모델로 몰래 바꾸지 않는다. 실패 시 초안을 복원하고 자동 재전송하지 않는다.
5. 독립 Folio는 **검색 또는 질문 → 근거로 묻기**에서 최대 세 구절을 선택한다. **주장 검토하기**에서 모델 제안을 고치고 근거별 지지·문맥·반박을 지정한다. 저장을 누르기 전에는 제안을 지식으로 채택하지 않는다.

Runo의 자료함과 질문 화면은 하나의 Folio 모델과 기존 Runo 계정 세션을 사용한다. 별도로 설치한 Folio 앱의 자료함과 계정은 독립적이다. 일반 대화 기록에 검색 질문과 원문을 덧붙이지 않는다. 다른 앱이 Runo SDK만 가져올 때는 호스트가 자료함과 질문 동작을 명시적으로 주입한다.

## 독립 앱과 재사용

- [Folio 앱](../Apps/FolioIOSApp.swift)은 자료와 지식을 편집한다. Runo가 없으면 로컬 검색과 편집을 그대로 쓴다. [Runo 앱](../../runo/Apps/Runo/RunoApp.swift)은 한 세션을 채팅과 자료 질문에 전달하고 자료 관리가 필요할 때만 Folio 화면을 연다. 별도 앱의 iOS 저장 공간을 임의로 읽지 않는다. 독립 Folio는 기기 전송 화면을 처음 열 때 근처 기기 탐색을 시작한다. Runo에서는 기기 전송 메뉴를 숨긴다.
- [화면과 도메인 로직 분리](https://martinfowler.com/bliki/PresentationDomainSeparation.html)에 따라 앱의 기능 조립과 화면 표현을 구분한다. 다른 앱에는 필요한 제품만 연결한다. 대화는 `RunoView(controller:)`, 자료는 `WikiRootView(model:)`로 시작할 수 있다. 단독 SDK가 다른 앱의 설정이나 검증용 인수를 읽지 않는다.
- [SwiftUI 환경값](https://developer.apple.com/documentation/swiftui/environmentvalues)으로 각 화면에 스타일을 전달한다. Runo는 `AgentUIStyle`로 글꼴·너비·제목·색을, Folio는 `FolioPalette`로 배경·표면·글자·강조색을 받는다. 함께 쓰는 앱은 하나의 색상표를 두 스타일에 연결한다. 앱의 선택은 해당 앱에만 저장한다.

## 비판적 검토와 책임 분담

이전 대화에서 정한 독립 SDK, 구독 GPT 기본 사용, 기기 모델의 제한된 역할을 유지했다. 기존 계획을 실제 호출 경로에 대입해 다섯 가지를 수정했다.

| 결정과 소유자 | 기존 안에서 실패하는 경우 | 적용한 설계와 근거 |
| --- | --- | --- |
| 범위와 동의 · Folio 앱 | 선택한 원문을 에이전트가 다시 찾으면 더 넓은 문서 권한과 이중 승인이 생긴다. | [검색 결과](../Sources/FolioUI/FolioKnowledgeQueryView.swift)를 [질문 화면](../Sources/FolioUI/FolioReadingView.swift)에서 재사용한다. 기존 Workspace로 실행 전후 판본·본문·자료함 세대를 대조한다. |
| 지식과 판본 · Folio | 에이전트에 별도 메모리나 색인을 두면 정정 후 두 답이 남는다. | [조회](../Vendor/KnowledgeKit/Sources/KnowledgeKitApple/WikiKnowledgeQuery.swift)와 [저장](../Vendor/KnowledgeKit/Sources/KnowledgeKitApple/WikiKnowledgeRecords.swift)은 기존 경로 하나다. FolioKnowledge가 작성 출처를 기록하고 FolioKnowledgeApple이 원문을 확인한다. [온톨로지 경계](../AGENTS.md)는 유지한다. |
| 작업 지시와 응답 검증 · Runo | 구절을 선택한 뒤 검색 도구를 다시 주면 범위가 넓어진다. | [FolioReadingAgent](../../runo/Knowledge/FolioReadingAgent/Sources/FolioReadingAgent/FolioReadingAgent.swift)가 모델별 지시와 입력 상한을 적용하고 응답의 번호와 연속 인용을 대조한다. |
| 계정과 실행 · Runo | 별도 저장소를 만들면 기존 세션을 찾지 못하고 같은 계정을 다시 등록할 수 있다. | [계정](../../runo/Providers/ChatGPT/Account/Sources/ChatGPTAccount/ChatGPTAccountSession.swift)과 [텍스트 공급자](../../runo/Providers/ChatGPT/TextProvider/Sources/ChatGPTTextProvider/ChatGPTProviderConnector.swift)는 각각 하나다. 로그인 주체와 모델 목록을 고정한다. |
| 채택과 정정 · 사용자 | 과거 기록을 먼저 철회하면 참조가 끊긴다. 정정안을 날짜순으로 고르면 동기화 충돌을 숨긴다. | [공통 편집기](../Sources/FolioUI/FolioKnowledgeAssertionView.swift)에서 이전 판본을 고정하고 [기존 쓰기](../Sources/FolioUI/WikiAppModel+Knowledge.swift)에 넘긴다. [분기 검사](../Vendor/KnowledgeKit/Sources/KnowledgeKitApple/WikiKnowledgeGraphQuery.swift)로 과거 기록과 미해결 변경안을 분리한다. |

### 조립과 제외 범위

[FolioIOS](../Apps/FolioIOSApp.swift) → [선택 패키지](../AgentIntegration/Package.swift) → [원문 재검사](../AgentIntegration/Sources/FolioReadingIntegration/InstallReading.swift) → [Runo 읽기 제품](../../runo/Knowledge/FolioReadingAgent/README.md) → ModelRuntime 순서로 실행한다. Folio 루트 SDK는 Runo와 독립적이다. 인접 runo가 없으면 앱에서 질문 기능만 빠진다. Runo 루트는 Folio의 OCR·검색 모델을 내려받지 않고 같은 읽기 소스를 빌드한다.

| 진입점 | 권한과 상태 | 선택 조건 |
| --- | --- | --- |
| FolioReadingAgent | 질문마다 새 요청. 대화 기록·도구 없음 | 사용자가 고른 구절에 답하는 기본 경로 |
| [FolioAgentTools](../../runo/Knowledge/FolioAgentTools/README.md) | 호스트가 연 FolioSession 안에서 허용한 기록만 검색 | 관리형 에이전트가 직접 검색해야 할 때만 기기 내 모델에 연결 |
| [KnowledgeAgent](../../runo/Agent/RunoPackage/Packages/KnowledgeAgent/README.md) | 한 근거의 승인 요청을 저장하고 같은 세션에서 복구 | 단일 읽기 도구의 승인 대기와 재개가 필요할 때 |

[AgentManager](../../runo/Agent/RunoPackage/Sources/RunoManager/AgentManager.swift)가 개인 지식 도구가 연결된 경우 외부 저장소를 기본으로 정한다. 같은 대화에 로컬 장기 메모를 겹치지 않는다. 기록을 읽을 때도 자료함 범위가 달라졌으면 중지한다. 도구가 없는 기존 대화의 기본값은 유지한다.

## 별도 ASK 문서 엔진

Folio가 원본·판본·지식 노트와 채택한 전제를 관리한다. 열린 FolioSession을 사용하는 ASKLibrary는 HWP·HWPX·DOCX·PDF·HTML의 해석, 편집 사본과 인용 위치를 맡는다. 지식 노트를 저장해도 추론 전제로 자동 채택되지 않는다.

문서 검색은 앱이 ASK의 `selectDocuments` 결과를 Runo의 [AgentTool.privateSearch](../../runo/Agent/RunoPackage/Sources/Runo/Tools/AgentTool.swift)에 등록한다. 앱이 권한을 부여하고 ASK가 선택 판본을 대조한다. Runo는 사용자 승인을 확인하고 실행한다.

외부 도구에는 [FolioMCPBridge](../AgentIntegration/Sources/FolioMCPBridge/FolioMCPBridge.swift)가 FolioCommandService의 명령 목록을 제공한다. [매니페스트](../AgentIntegration/Package.swift)의 SwiftMCP 의존성이 통신을 담당한다. 이전 ASK 색인에 연결한 Knowledge, KnowledgeSelection, PassageCommands 패키지는 제거했다.

### 지식 노트와 명제

앱이 승인한 종합문을 원문 파일에 저장한다. 노트 수정에는 직전 판본을 요구한다. 개념과 관계 명제를 채택할 때는 현재 노트에서 직접 인용할 수 있는 구절을 확인한다. 개인 관계 규칙이 없을 때만 별도로 승인을 요청한다. 개념별 검토 후 관계를 검토하고 Folio에서 다시 읽는다. 중단 전에 승인한 항목은 각자 유지된다. 명제의 출처는 노트이며 그 노트의 원문 인용은 ASK가 다시 대조한다. 원문의 변경으로 Folio의 명제가 자동 삭제되지 않는다.

## 기존 ChatGPT 연결을 사용하는 순서

1. **이미 로그인한 Runo 호스트**는 [앱 진입점](../../runo/Apps/Runo/RunoApp.swift)에서 로그인 세션과 현재 모델을 조회하는 함수를 `FolioReadingAgent(account:selection:)`에 전달한다. 기기 모델은 Runo가 이미 구성한 런타임을 쓴다. ChatGPT는 같은 계정과 연결을 쓴다. 전송 전후 모델이나 계정이 바뀌면 처리를 중단한다. 로그인과 로그아웃은 Runo 설정에서만 한다.
2. **독립 앱**은 앱 안에서 세션을 하나만 공유한다. 기기 키체인에 유효한 연결이 있으면 그대로 사용하고, 만료가 임박하면 같은 세션의 갱신 작업을 공유한다. 일시적 오류는 기존 연결을 유지한다. 갱신 권한이 영구 거부되면 기존 앱 ID로 다시 로그인한다.
3. **새 등록**은 기존 발급 ID가 없고 사용자가 선택한 경우만 시작한다. [등록 처리](../../runo/Providers/ChatGPT/Account/Sources/ChatGPTAccount/DirectRegistration.swift)는 정상 콜백에서 받은 ID를 코드 교환 전에 보관한다. 신원과 구독 권한을 확인하기 전에는 모델을 사용하지 않는다. 로그아웃은 갱신 토큰 철회를 시도하고 로컬 토큰을 지운다. 등록 정보는 남긴다.
4. **앱 간 경계**에서 표시 이름으로 계정이나 등록을 찾지 않는다. iOS의 별도 앱끼리 같은 연결을 쓰려면 [공유 키체인 권한](https://developer.apple.com/documentation/security/sharing-access-to-keychain-items-among-a-collection-of-apps), 같은 호스트로 취급할 근거와 프로세스 간 갱신 조정이 필요하다. 이번 변경은 앱 사이에 자격 증명을 복사하지 않는다. Codex용 자격 증명과 공개 앱의 직접 사용 권한도 서로 교환하지 않는다.

### 일반 입력창 검증

2026-12-25 · iPhone 15에서 [일반 입력창](../../runo/Qualification/RunoConsumer/UITests/ConsumerUITests.swift)을 사용했다. Runo가 열린 뒤 빈 자료함에 합성 노트를 작성하고 재실행했다. 모의 응답이나 앱 실행 인수는 사용하지 않았다.

- 첫 실행에서는 대화가 자료함 복원 전의 세대 번호를 보관해서 전송 후 결과가 보이지 않았다. 요청의 서버 처리 여부는 미확인이다. 자료함 복원 후 대화를 생성하고 세대가 바뀌면 전송을 막도록 수정했다.
- 수정 빌드에서 같은 질문과 원문 한 건, 추가 첨부 없음, ChatGPT 연결 상태를 확인한 뒤 화살표를 한 번 눌렀다. 비회원 토요일 입장에 대해 13시 불가·15시 가능·14시부터 입장이라는 답변을 받았다. 인용한 문장 `HorizonPool47 admits nonmembers on Saturdays starting at 14:00.`은 원문의 UTF-8 바이트와 일치했다. 인용을 눌러 원문 5–7행을 열었다.
- **+** 에서 텍스트 추가와 삭제를 확인했다. 파일·사진·클립보드와 텍스트 첨부의 실제 모델 전송은 이번 기기 검사에 포함하지 않았다. 첨부는 비교 자료이며 모델이 인용할 수 있는 대상은 선택된 Folio 구절이다.
- 사진과 파일은 여러 개를 한 번에 골라 입력란 위에서 확인하고 화살표 한 번으로 보낸다. [Runo의 첨부 설정](../../runo/SDK.md#iphone-첨부)에 따라 한 질문에 최대 네 개를 추가한다. 사진은 기기에서 한 장씩 전송용 JPEG로 변환한다. 원문 한 건은 별도다. 여러 질문을 병렬로 보내거나 초과분을 자동 분할하지 않는다.
- [로컬 에이전트 검사](../../runo/UI/Chat/Tests/RunoChatUITests/FirstMessageSkillComposerTests.swift)에서 글 파일·사진·PDF·직접 입력한 글을 한 질문에 순서대로 전달했다. 읽기 오류와 용량 초과 때 기존 첨부가 유지됐고, 다섯 번째 첨부와 총량을 초과한 직접 호출은 전송 전에 차단됐다. Runo 0.4.1에서 합성 JPEG 한 장(6,201,190바이트)을 네 번 변환해 한 요청(사진 합계 8,091,124바이트)으로 전달하고 후속 질문까지 확인했다. [원문 질문 검사](../../runo/Knowledge/FolioReadingAgent/Tests/ReadingTests/ReadingTests.swift)는 8MiB의 합성 입력을 허용하고 다섯 번째 사진을 거절했다. 두 검사 모두 실제 구독으로 사진을 보내지 않았다.
- 자료 질문과 일반 대화의 초안은 분리한다. 자료 대화는 현재 화면에서만 유지한다. 자료가 없을 때 일반 대화로 자동 전송하지 않는다.

## 모델별 실행 계약

| 항목 | 구독 GPT | 기기 모델 |
| --- | --- | --- |
| 사용 조건 | 사용자가 직접 연결한 계정의 목록에서 선택한 모델과 전송 동의 | iOS 26 이상에서 [Apple 공급자](../../runo/Providers/AppleSystemModel/Sources/AppleSystemModelProvider/FoundationModelsClient.swift)의 사용 가능 상태를 확인 |
| 우선 작업 | 한 구절 설명, 여러 구절의 대상·시점 비교, 반례·예외와 충돌 설명 | 한 구절의 명시적 조건·부정·수치 확인. 여러 구절은 한계를 알리고 명시된 차이만 비교 |
| 입력 상한 | 질문 2,048바이트, 구절당 16,384바이트, 입력 JSON 51,200바이트 | 질문 2,048바이트, 입력 JSON 4,096바이트. 초과 시 잘라 보내지 않음 |
| 실패 | 로그인 만료, 권한 거절, 사용량 제한, 연결 중단 시 재전송하지 않음 | 기기 미지원, 문맥 초과, 형식 오류 시 직접 검토 가능. 외부 전송 없음 |

두 경로 모두 도구 0개, 독립된 요청 ID, Runo 생성 요청 기본 제한 30초, 출력 4,096바이트다. 응답은 한 문장과 근거별 번호·직접 인용으로 요청한다. 검증기는 빈 근거, 범위 밖 번호, 중복 번호, 예상하지 않은 필드와 중단된 응답을 거절한다. **인용이 일치해도 결론이 참이라는 보장은 없다.** 채택할 때 공급자·모델 식별자와 입력 해시를 보존한다. [기존 기기 자동 추출](../Sources/FolioCore/FolioOnDeviceKnowledgeSuggestions.swift)은 별도 구조화 작업으로 유지한다.

## 구현 순서와 판정

| 단계 | 구현하고 확인한 내용 | 남은 통과 조건 |
| --- | --- | --- |
| P0 독립성 | 인접 Runo가 없는 Folio 사본에서 지식 조회·그래프·기록 검사 22개 통과. Runo 루트의 Folio 원격 의존을 제거한 뒤 일반 의존성 해석과 루트 읽기 제품 빌드 성공 | iPhone 15에서 별도 앱으로 설치해 첫 화면을 열었다. 외부 배포용 Folio 0.8.0 원격 LFS 검색 모델 누락은 별도 배포 문제로 남는다. |
| P1 조립 | 54개 매니페스트와 251개 타깃의 내부 참조에서 누락과 순환이 없었다. 배포 구조 검사 12개와 패키지 추출 검사 9개 통과. 관리형 KnowledgeAgent 빌드 성공 | 승인 대기 중 앱을 종료하고, 같은 대상에서만 복구되는지 실기기로 검사 |
| P2 구독 | [기존 계정으로 구독 응답과 인용 대조 완료](#일반-입력창-검증). Account 80개, Text 16개, TextProvider 4개, Image 11개 통과. [발급 직후 실패·동시 갱신·재시작·로그아웃 검사](../../runo/Providers/ChatGPT/Account/Tests/ChatGPTAccountTests/DirectSessionTests.swift)는 합성 응답을 사용했다. [401 회귀 검사](../../runo/Providers/ChatGPT/Text/Tests/ChatGPTTextTests/ChatGPTModelCompletionTests.swift)에서 기존 계정 경로의 전송은 1회였다. | 다음 자연 만료 시 자동 갱신과 로그인 창 복귀 확인. 로그아웃은 별도 시험 계정에서만 검사 |
| P3 모델 구분 | GPT 합성 사례 한 건 통과. [지시와 인용 검사](../../runo/Knowledge/FolioReadingAgent/Tests/ReadingTests/ReadingTests.swift)에서 번호 중복과 원문 불일치를 거절했다. | 기기 모델의 한국어 부정·단위·예외를 검토한다. 긴 입력은 자동 분할하지 않는다. |
| P4 채택·정정 | [판본 변경과 재개](../Tests/FolioKnowledgeTests/KnowledgeLookupTests.swift)에서 이전 인용 보존·명시적 정정·저장 영수증 복원과 최신 판단 우선 조회를 확인했다. | 실제 강제 종료와 부분 동기화, 동시에 서로 다르게 정정하는 경우를 실기기에서 대조 |
| P5 성능 | [파생 색인](../Vendor/KnowledgeKit/Sources/KnowledgeKit/WikiKnowledgeProjection.swift)의 벡터 코덱을 바꾸고 [이전 JSON 읽기와 손상 복구](../Tests/FolioKnowledgeTests/KnowledgeQueryTests.swift)를 유지했다. | 같은 기기·판본·질문으로 전체 구간을 측정하고 정확도가 떨어지면 변경 철회 |

### 100배 목표를 판단하는 방법

기존의 143배·275배 수치는 배열이 메모리에 준비된 뒤 계산만 잰 실험이다. 앱에서 사용하는 수치로 채택하지 않는다. 이번에는 실제 코덱을 최적화 빌드로 추출해 같은 384차원 벡터를 1,024회씩 복원하고 정규화했다. Mac에서 원소를 `sin(Double(i)) / 14`로 고정하고 두 형식의 측정 순서를 번갈아 바꿨다. 두 번 예열한 뒤 20쌍을 측정해 정렬한 값 중 10번째와 19번째를 사용했다. 다른 빌드도 실행 중이었다.

| 같은 입력 | 이전 JSON | 새 형식 |
| --- | ---: | ---: |
| 벡터 한 개 | 7,991바이트 | 4,104바이트 |
| 1,024회 복원·정규화 p50 | 295.20ms | 63.87ms |
| 1,024회 복원·정규화 p95 | 351.81ms | 122.04ms |

이 구간은 p95 **2.88배**다. 두 출력 배열은 같았다. 실제 SQLite 읽기, 의미 검색 모델, 정렬, 출처 검증과 화면 열기는 제외했다. 기존 행은 다시 색인될 때 새 형식을 쓴다. 전체 100배는 미달성이다.

다음 측정은 [기존 평가 도구](../Tools/SearchEvaluation/SemanticEvaluation.swift)에서 같은 iPhone·자료 판본·질문을 고정한다. 검색 제출부터 정확한 원문 위치가 열릴 때까지 첫 실행과 반복 실행의 p95를 나눈다. 키워드와 뜻 검색, 모델 답변도 분리한다. 상위 5개 정답 포함률, 인용 열기 성공률, 부정·조건 보존율, 최고 메모리와 색인 준비 시간도 기록한다. 실패도 집계한다. 권한 밖 전송, 잘못된 인용 연결, 중복 저장은 한 건이라도 출시를 막는다.

## 출시 전 실기기 판정

- 토요일 14시부터 비회원도 들어갈 수 있다는 합성 구절로 13시 불가와 15시 가능을 각각 검사한다. 문장과 인용을 따로 평가한다. 선택하지 않은 자료, 다른 대화 또는 사용자 자료가 요청에 포함되면 실패다.
- 로그인·목록 조회·질문 전송·결과 확인을 별도로 센다. 취소·한도·응답 유실 후 추가 전송과 자동 저장은 0건이어야 한다. 같은 호스트에서 재시작 후 새 등록이 없어야 한다.
- 기존 검사에서 한국어·영어 혼합 검색과 PDF 문자 인식은 재실행에 따라 결과가 달랐다. 같은 자료·빌드·기기에서 반복 통과할 때까지 안정성 판정을 보류한다.
