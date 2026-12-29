# MONEYFY UI/UX 리뷰

[수정 후 화면과 검증 결과](after/README.md) · 아래 내용은 수정 전 기준이다.

**종합 판정 · Critical issues**  
개인 투자자가 보유 자산을 보고, 거래가 잔액에 미치는 영향을 확인하고, 이후 성과를 설명할 수 있게 하는 앱이다. 가장 좋은 순간은 돈과 수량이 어떻게 바뀌는지 저장 전에 보여 줄 때다. 가장 큰 약점은 숫자가 길어지거나 글자를 키워야 할 때 핵심 정보부터 읽기 어려워진다는 점이다.

## 범위와 근거

2026-12-18 작업 트리의 Flutter 모바일 앱을 iPhone 관점에서 검토했다. 아래 코드 경로는 프로젝트 루트 기준이다. 인용은 apple-design에 포함된 HIG 사본의 파일과 절을 가리킨다. 한국어 문구와 화면 구성 제안은 리뷰어 판단이다.

- **렌더링** — SUIT 폰트, 360×800 논리 픽셀, 별도 임시 DB와 합성 데이터로 위젯을 그렸다. 시작 게이트를 건너뛰고 다섯 탭을 전환했다. 홈·포트폴리오·거래 탭 진입은 로딩 화면까지 확인했다. 거래 내역은 별도로 7건을 주입했다. 분석은 메뉴와 로딩 상태, My는 인증 설정이 없는 경우를 확인했다.
- **확대 실험** — 현재 앱과 같은 0.94배와 앱의 고정을 우회한 선형 2배를 비교했다. 2배는 수정 시 드러날 문제를 찾는 모의 조건이다. 실제 iOS 최대 크기와 동일하다고 가정하지 않았다. 테스트에서 예외를 수집해 캡처를 계속했으므로 실행 종료 상태와 별도로 예외를 판정했다.
- **코드 중심** — 자산·종목·현금 계좌 상세와 입력, 이동·거래 수정·삭제, 목표 비중, 성과·진단·배당·리서치·채팅, 기록, 인증·동기화·내보내기를 검토했다. 실계정 동기화, 전체 상세 화면 렌더링, 실기기 VoiceOver와 키보드, 고대비·투명도 감소·동작 줄이기, 태블릿과 데스크톱은 검증하지 않았다.

## Critical · 접근성

### C1. 앱 전체의 글자 크기가 고정된다

`lib/main.dart:114–137`에서 사용자 배율을 매번 0.94로 덮어쓴다. `lib/design_system/app_typography.dart:57–75`의 본문 16과 캡션 13은 각각 15.04, 12.22 논리 픽셀로 표시된다. 사용자 설정을 올려도 그대로다. 앱 루트의 덮어쓰기를 제거하고 기본 밀도는 타이포그래피에서 조정한다. C2와 C3를 같은 변경에 포함한다.

> `accessibility.md › Vision` “Support larger text sizes.”

### C2. 거래 금액이 클수록 글자가 작아진다

`lib/components/rows/transaction_history_row.dart:147–180,205–216`에서 설명과 금액이 가로 폭을 나눠 쓰고 금액에는 FittedBox.scaleDown이 적용된다. 7건 중 같은 입금 행의 +₩4,118을 +₩1,234,567,890으로 바꾸면 옆 행보다 현저히 작아진다. 2배에서는 계좌명은 여러 줄로 커지지만 금액 확대는 제한된다.

LayoutBuilder와 TextPainter로 현재 TextScaler에서 필요한 폭을 측정한다. 금액이 안 들어가면 날짜·계좌 아래에 금액 전용 줄을 두고 부호, 통화, 전체 자릿수를 보존한다. 거래 메뉴는 첫 줄 끝에 둔다. 큰 금액이 있는 행만 높아지는 편이 거래 확인에 유리하다.

| 일반 거래 | 긴 금액 | 글자 2배 |
|---|---|---|
| ![기본 거래](trade0.94.png) | ![큰 입금](large0.94.png) | ![글자 확대](trade2.0.png) |

> `typography.md › Ensuring legibility` “Use font sizes that most people can read easily.”

### C3. 스냅샷 캘린더가 확대에 취약하고 날짜 상태가 누락된다

`lib/features/account/widgets/snapshot_calendar_section.dart:147–195,316–365`에서 2026년 11월을 2배로 그렸을 때 30개 날짜 칸 모두 아래로 8px씩 넘쳤다. 아래 붉은 띠는 Flutter의 디버그 표시다. 스냅샷 유무는 주로 색으로 구분한다. 기준일 색이 우선해서 그날 스냅샷까지 있으면 구별하기 어렵다. 거래 점과 기준일도 날짜별 접근성 설명에 빠져 있다.

TableCalendar.rowHeight를 확대된 글자 높이와 점, 간격, 패딩에 맞춘다. 날짜별 Semantics에 전체 날짜·기준일·저장 기록·거래 유무·선택 상태를 조합한다. 스냅샷은 별도 모양으로 표시한다. 거래만 있는 날은 해당 거래를 열거나 누르기 전에 열 수 있는 기록을 알려 준다. 지금은 눌러야 스냅샷이 없다는 안내를 받는다.

| 현재 배율 | 고정 해제 후 2배 실험 |
|---|---|
| ![기본 달력](calendar0.94.png) | ![확대 시 넘침](calendar2.0.png) |

> `accessibility.md › Vision` “Convey information with more than color alone.”

### C4. 입출금 금액의 대비가 부족하다

`lib/features/transactions/screens/transactions_page.dart:1445,2097–2098`, `lib/design_system/spec/visual_spec.dart:18–34,59–66`, `lib/design_system/app_theme.dart:246,276` 기준이다. SUIT 16 SemiBold 금액에 일반 크기 텍스트 기준 4.5:1을 적용했다. 아래는 불투명 sRGB 색상값으로 계산한 결과다. 캡처에서 자동 추정된 칩 대비는 배경 샘플링 오차 가능성이 있어 판정에서 제외했다.

| 전경 / 배경 | 현재 | 권장 |
|---|---|---|
| 입금 파랑 #3A6DFF / 흰색 | 4.36:1 | #2757D8로 6.10:1 |
| 출금 빨강 #E93A51 / 흰색 | 4.05:1 | #C02440으로 5.89:1 |
| 흰 글자 / 기본 파란 버튼 | 4.36:1 | #2757D8 배경에서 6.10:1 |
| 본문 #111111 / 흰색 | 18.88:1 | 유지 |
| 보조문 #595959 / 흰색 | 7.00:1 | 유지 |
| 기존 파랑·빨강 / 다크 카드 #16181C | 4.07:1 · 4.39:1 | 다크 전용 밝은 전경 필요 |

기존 브랜드 블루는 워드마크와 선택 표시에서 유지할 수 있다. 금액용 전경과 버튼 배경을 역할별로 분리한다. 제안한 라이트 색상을 다크에 그대로 쓰면 대비가 더 떨어진다.

> `accessibility.md › Vision` “Up to 17 pts” · “4.5:1”

## 개선 우선순위

### High · 탭마다 무엇을 할 수 있는지 보여 주기

`lib/features/shell/screens/app_shell_page.dart:43–67,628–651`에서 홈·포트폴·거래·분석·My에 접근성 이름과 선택 상태가 있지만, 눈에는 아이콘만 보인다. 원형 그래프와 막대그래프 중 어디에서 비중을 바꾸고 성과를 보는지 처음에는 추측해야 한다. **홈 · 비중 · 거래 · 분석 · 내 정보**를 아이콘 아래에 표시하고 화면 제목도 맞춘다. 포트폴리오의 종목 검색까지 강조하려면 ‘비중’ 대신 ‘포트폴리오’를 폭별로 검증한다. 현재 캡슐을 유지하면 고정 높이를 풀고 하단 스크롤 여백도 함께 늘린다.

> `tab-bars.md › Best practices` “Include tab labels to help with navigation.”

### High · 거래 저장 결과와 서버 반영 상태 분리

`lib/features/transactions/screens/forms/transaction_form_page.dart:565–584`, `cash_transaction_form_page.dart:279–363`은 동기화 반환값을 사용하지 않고 폼을 닫는다. `lib/features/sync/services/sync_service.dart:137–202`에서 false는 이미 동기화 중인 경우와 서버 거절 모두에 쓰인다. 이 경로에서 다른 기기에 반영됐는지 판단하기 어렵다. 데이터 유실은 확인되지 않았다.

저장 직후 목록으로 돌아가면서 기기 저장 성공을 알린다. 전송 대기 건수와 서버 확인 상태를 조회해 대기가 실제로 남았을 때만 ‘이 기기에 저장했어요 · 동기화 대기’를 표시한다. 재시도는 동기화만 수행한다. 거래 자체가 저장되지 않은 경우 입력값을 유지하고 해당 필드에서 해결 방법을 안내한다.

> `feedback.md › Best practices` “Consider integrating status feedback into your interface.”

### High · 오류 화면에서 복구할 수 있게 하기

- `lib/features/auth/screens/startup_gate.dart:53–54,169–186`은 예외 문자열을 펼쳐 보여 주고 재시도 동작이 없다. ‘앱을 시작하지 못했어요’ 아래에 ‘다시 시도’를 두고 기술 정보는 접는다. 긴 메시지는 스크롤 가능하게 한다.
- `lib/features/account/screens/my_page.dart:70–99`의 미설정 상태는 설정 파일과 Supabase 키를 안내한다. ‘설정하기’를 눌러도 안내만 뜬다. 일반 사용자에게는 ‘현재 이 기기에서만 사용할 수 있어요’와 ‘이용 범위 보기’를 제공하고 개발용 지침은 디버그 빌드에 둔다. 정상 설정된 배포판의 기본 화면으로 확인된 현상은 아니다.
- `lib/features/transactions/screens/forms/transaction_form_page.dart:1235–1238,1591–1608`에서 자산 조회 오류와 빈 목록이 합쳐진다. 해당 종목에 연결할 자산군을 고르는 단계에서 로드 실패 시 ‘자산군 추가’로 잘못 유도할 수 있다. hasError를 먼저 처리하고 ‘다시 불러오기’를 제공한다.

> `writing.md › Best practices` “Be action oriented.”

### High · 시스템 화면 모드 지원

`lib/main.dart:110–112`에서 다크 테마까지 등록하고 라이트로 고정한다. C4의 전경 대비와 차트·시트의 선택 상태를 양쪽 모드에서 먼저 확인한 후 ThemeMode.system으로 전환한다. 고대비는 별도 확인이 필요하다.

> `dark-mode.md › Best practices` “Ensure that your app looks good in both appearance modes.”

### Medium · 분석과 리서치에서 목적을 먼저 보여 주기

`lib/features/analysis/screens/analysis_page.dart:97–209`에서 총자산 차트와 과거 날짜 기록 사이에 분석 메뉴, 리서치, 뉴스가 이어진다. 특정 날짜의 변동을 찾으려면 관련 없는 카드를 지나야 한다. 총자산 차트에 ‘날짜별 기록’을 붙이고 캘린더로 바로 이동시킨다. ‘RAG채팅’은 ‘뉴스·Reddit에 질문하기’로 바꾼다. `lib/features/analysis/screens/reddit_chat_page.dart:450–468`의 예시도 ‘엔비디아 관련 뉴스와 Reddit 반응을 비교해 줘’처럼 사건 발생을 전제하지 않는 문장이 좋다.

> `layout.md › Visual hierarchy` “Group related items to clearly express related information or functions.”

### Medium · 인증 폼과 거래 필터의 조작 부담 줄이기

`lib/features/auth/screens/login_page.dart:355–397`, `signup_page.dart:148–150`의 키보드 닫기 영역이 이름 없는 탭 대상으로 검출됐다. 배경 GestureDetector에 excludeFromSemantics를 적용하고 입력 필드는 유지한다. AutofillGroup과 이메일·비밀번호용 autofillHints를 지정한다. 비밀번호 표시 전환 버튼에는 동작에 맞는 tooltip을 제공한다.

거래 유형 칩의 접근성 트리에서 매수·매도 높이는 30이다. iOS 기본 권장 44pt와 최소 28pt를 구분해야 한다. 히트 영역 실측은 추가로 필요하다. 좁은 화면에서 가로 스크롤과 선택을 함께 쓰므로 시각 높이를 유지하되 터치 여백을 확보한다. Flutter의 iOS 자동 검사에서는 해당 화면의 실패가 보고되지 않았다.

> `accessibility.md › Mobility` “44x44 pt” · “28x28 pt”

| 분석 메뉴 | 설정 누락 시 My | 로그인 | 회원가입 |
|---|---|---|---|
| ![분석](분석.png) | ![미설정](My.png) | ![로그인](login0.94.png) | ![가입](signup0.94.png) |

## 유지할 강점과 디자인 방향

**MONEYFY를 기억하게 할 요소는 거래 전후의 숫자다.** 홈에서는 총액과 변동, 포트폴리오에서는 현재 비중과 목표, 거래에서는 저장 전후 잔액을 같은 순서로 읽히게 한다. SUIT와 흰 바탕은 이 목적에 잘 맞는다. 숫자는 오른쪽에 정렬하고 무엇이 바뀌는지 짧은 단위와 부호를 남긴다. 거래 첫 화면의 ‘표시 7건 · 전체 7건’은 필터가 없을 때 ‘총 7건’으로 줄여도 정보 손실이 없다. 이 단락은 제품 디자인 제안이다.

| 흐름 | 다음 수정에서도 지킬 동작 | 코드 근거 |
|---|---|---|
| 홈 → 첫 자산 | 빈 상태에서 바로 추가하고 환율 미확인 시 원화 총액을 보류 | lib/features/portfolio/screens/portfolio_dashboard_page.dart:682–688,1592–1626 |
| 포트폴리오 → 종목·현금 | 검색과 비중 선택에서 상세로 연결하고 현재가가 없으면 조정액 보류 | lib/features/portfolio/screens/portfolio_page.dart:205–245,1053–1055 · lib/features/portfolio/widgets/rebalancing_section.dart:60–78 |
| 자산군 관리 | 과거 내역을 남기는 사용 종료와 빈 자산군 삭제를 구분 | lib/features/portfolio/screens/asset_detail_page.dart:140–178 · lib/db/app_database.dart:3393–3399 |
| 거래 수정·삭제 | 연결 정산까지 삭제되는지 알리고 취소와 확정을 구분 | lib/features/transactions/screens/transaction_change_dialog.dart:28–72 |
| 성과·자산 추이 | 관측 기간과 수익률 근거를 표시하고 차트에서 이전·다음 지점을 읽을 수 있게 함 | lib/features/analysis/screens/investment_performance_page.dart:223–268 · lib/components/charts/value_history_card.dart:617–629 |
| 계정·내보내기 | 동기화 건수 사전 확인, 이름·금액 노출 선택, 복사 범위 안내 | lib/features/account/screens/my_page.dart:346–355 · lib/features/account/screens/summary_export_page.dart:46–74 |

> `charts.md › Best practices` “Make every chart in your app accessible.”

## 수정 후 통과 조건

1. 320·360·430 폭에서 기본, 2배, 실기기 최대 글자 크기로 긴 계좌명과 10자리 입금액을 함께 확인한다. 금액 축소·잘림, 날짜 칸 넘침, 키보드에 가린 저장 버튼이 없어야 한다.
2. VoiceOver로 기준일과 거래·저장 기록이 겹친 날짜를 읽고, 차트 값을 바꾸고, 거래 옵션에서 취소까지 수행한다. 탭은 이름과 선택 상태를 한 번씩 읽어야 한다.
3. 라이트·다크·고대비에서 금액과 버튼의 실제 배경을 기준으로 대비를 다시 잰다. 동작 줄이기와 투명도 감소에서 떠 있는 탭 바의 가독성도 확인한다.
4. 네트워크 끊김, 서버 거절, 로컬 저장 실패, 동기화 진행 중을 따로 재현한다. 재시도 후 같은 거래가 한 건만 남고 화면 설명과 실제 상태가 일치해야 한다.
