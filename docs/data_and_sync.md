# Data And Sync Flow

MONEYFY는 local-first 앱입니다. 화면은 대부분 로컬 Drift SQLite DB를 읽고, 로그인 상태에서는 Supabase Edge Functions를 통해 원격 DB와 동기화합니다.

## Data Layers

```mermaid
flowchart TB
  UI["Pages and components"] --> Services["Services"]
  UI --> DB["AppDatabase / Drift"]
  Services --> DB
  Services --> Edge["Supabase Edge Functions"]
  Edge --> PG["Supabase Postgres"]
  Edge --> APIs["KIS / Finnhub / OpenAI / FX"]
```

| 계층 | 대표 파일 | 책임 |
| --- | --- | --- |
| UI | `lib/pages/`, `lib/components/` | 사용자의 입력, 조회, 화면 상태 |
| Service | `lib/services/` | 인증, 동기화, 외부 API 호출, 캐시 |
| Local DB | `lib/db/app_database.dart` | 로컬 테이블, 마이그레이션, 원장 계산 |
| Edge Functions | `supabase/functions/` | 원격 동기화, 뉴스/AI/스냅샷 서버 작업 |
| Remote DB | `supabase/migrations/` | Supabase Postgres schema |

## Local Drift Tables

`lib/db/app_database.dart`에 정의된 주요 테이블입니다.

| 테이블 | 의미 |
| --- | --- |
| `Assets` | 자산군 또는 포트폴리오 그룹 |
| `Holdings` | 개별 보유 종목 |
| `CashAccounts` | 현금 계좌 |
| `TransactionEvents` | 정규화된 거래 이벤트 헤더 |
| `TransactionLines` | 거래 이벤트의 회계/원장 라인 |
| `DailyPortfolioSnapshots` | 일별 총자산 스냅샷 |
| `DailyPortfolioSnapshotItems` | 스냅샷 시점의 자산군 항목 |
| `DailyPortfolioSnapshotHoldingItems` | 스냅샷 시점의 보유 종목 항목 |
| `AssetAllocationTargets` | 목표 자산 비중 |
| `ExchangeRates` | 표시 통화 환산용 환율 |
| `MarketNewsCaches` | 시장 뉴스 요약 로컬 캐시 |
| `CompanyNewsCaches` | 보유 종목별 뉴스 요약 로컬 캐시 |

`Transactions`와 `CashTransactions`도 로컬 Drift 코드에 남아 있지만, 현재 Supabase remote schema는 ledger 중심으로 재구성되어 legacy transaction table을 archive/drop한 이력이 있습니다. 신규 흐름은 `TransactionEvents`와 `TransactionLines`를 기준으로 이해하는 편이 좋습니다.

## Ledger Model

거래는 하나의 이벤트와 여러 라인으로 표현됩니다.

```mermaid
flowchart LR
  Event["transaction_events"] --> Line1["asset / holding line"]
  Event --> Line2["cash account line"]
  Event --> Line3["fee / tax / income line"]
```

예를 들어 매수 거래는 보유 종목 수량과 원가를 늘리는 라인, 결제 현금을 줄이는 라인으로 나뉩니다. 이렇게 분해하면 매수/매도/배당/이자/이체/환전을 같은 방식으로 집계할 수 있습니다.

`AppDatabase`는 원장 라인을 이용해 다음 값을 다시 계산합니다.

- 보유 수량
- 남은 원가
- 실현손익
- 배당/이자 수익
- 현금 계좌 잔액
- 월별/통화별 성과

### 거래 찾기와 변경 확인

- 거래 목록은 한 원장 이벤트를 한 번만 표시한다. 계좌·종목 필터에는 화면에 표시할 수 있는 원거래, 결제 계좌, 이체·환전 양쪽 계좌가 모두 참여한다. 그룹과 계좌를 함께 선택하면 같은 라인의 소속을 확인한다.
- 정산 행에서 원거래를 열 때 이벤트와 라인의 식별자를 검증한다. 원거래를 특정할 수 없거나 연결된 자산이 숨겨졌거나 사용 종료된 경우 임의의 다른 거래로 연결하지 않는다.
- 거래 수정·삭제 미리보기는 Drift 트랜잭션 안에서 실제 원장 처리 후 수량과 잔액을 읽고 전체를 롤백한다. 확인 창을 띄운 동안 DB 트랜잭션을 유지하지 않는다. 확정 시 원거래와 잔액 변화를 다시 검증하고 미리보기와 다르면 저장을 취소한다. 동기화는 확정 후에만 요청한다.

## Sync Payload

동기화 대상 row에는 대체로 아래 메타데이터가 붙습니다.

| 필드 | 의미 |
| --- | --- |
| `client_id` | 기기 로컬에서 생성한 안정적인 식별자 |
| `dirty` | 원격으로 아직 push되지 않은 변경 |
| `last_modified_at` | 변경 시각 |
| `deleted_at` | soft delete 시각 |

`SyncService.syncNow()`는 `AppDatabase.buildDirtySyncPayload()`로 dirty row를 모아 `sync-local-db` Edge Function에 보냅니다. 서버가 정상 처리하면 `markDirtySyncPayloadAsSynced()`가 dirty 상태를 정리합니다.

### My 화면의 동기화 표시와 내보내기

- 마지막 서버 확인 시각은 기기에서 계정별로 기록합니다. 전송 데이터 전체가 승인되거나 자산 종료·재개가 적용되거나 원격 원장이 로컬에 반영됐을 때 갱신합니다. 빈 전송, 미리보기 조회, 일부 행만 승인된 전송은 갱신하지 않습니다. 이 시각 이후에도 새 변경사항이 대기할 수 있습니다.
- 대기 건수는 삭제를 포함한 자산, 종목, 현금 계좌, 거래, 스냅샷 메모, 종료·재개 요청의 합입니다. 거래는 변경된 이벤트와 원장 행을 이벤트 ID로 묶어 이체 양쪽을 한 건으로 셉니다.
- ‘이 기기와 동기화’는 승인 전에 계정과 보낼 변경 건수, 현재 서버의 자산·종목·현금 계좌·거래 건수를 보여줍니다. 과거 스냅샷은 별도입니다. 승인 시 계정과 변경 내용을 다시 검증하고, 대기 중인 변경을 먼저 전송한 뒤 원격 데이터를 새로 받습니다. 취소하면 소유자 연결, 일지 백업 복사, 전송, 로컬 교체를 실행하지 않습니다. 소유자 없는 일지를 교체할 때는 백업 복사를 명시적으로 승인받고, 교체 직전에도 일지가 그대로인지 확인합니다.
- GPT용 내보내기는 기본적으로 금액·수량, 이름·티커, 거래 내역을 제외합니다. 최근 거래는 오늘을 포함해 7일입니다. 숨김 항목과 연결된 거래, 거래 메모, 과거 스냅샷 총액은 선택해도 내보내지 않습니다. 사용자가 복사를 눌러야 미리보기와 같은 텍스트를 클립보드에 기록합니다.

## Sync Conflict Policy

여러 기기에서 같은 `client_id` row를 수정하면 `last_modified_at`을 기준으로 충돌을 판정합니다.

| 상황 | 기준 |
| --- | --- |
| 서버 row가 없거나 서버 `last_modified_at`이 없음 | 클라이언트 변경 수락 |
| 클라이언트 `last_modified_at`이 서버보다 최신 | 클라이언트 변경 수락 |
| 클라이언트와 서버 `last_modified_at`이 같음 | 클라이언트 변경 수락 |
| 서버 `last_modified_at`이 클라이언트보다 최신 | 서버 우선, 클라이언트 push 거절 |

정책 이름은 `last_modified_at` 기반 last-writer-wins입니다. 단, tie는 같은 payload 재전송을 안전하게 처리하기 위해 클라이언트 수락으로 봅니다.

`sync-local-db`는 row별로 `accepted_client_ids`와 `conflicts`를 반환합니다. 앱은 `accepted_client_ids`에 모든 행이 포함되고 충돌이 없을 때 전송이 완료된 것으로 봅니다. 기본 동기화는 충돌이나 승인 누락이 있으면 대기 상태를 유지하고 원격 데이터로 교체하지 않습니다. 전송 중 다시 수정된 행도 다음 동기화를 위해 대기 상태로 둡니다.

삭제도 동일한 정책을 따릅니다. `deleted_at`이 있는 soft delete payload라도 `last_modified_at`이 서버보다 오래되면 삭제가 적용되지 않습니다. 거래는 `transaction_events`와 `transaction_lines`가 각각 같은 기준으로 판정되며, 이벤트와 라인은 같은 사용자 조작에서 같은 `last_modified_at`을 갖도록 유지해야 합니다.

## Pull Flow

앱 시작, 로그인 상태 변경, 앱 resume 시 다음 흐름이 실행됩니다.

```mermaid
sequenceDiagram
  participant App as Flutter app
  participant Sync as SyncService
  participant Fn as Edge Functions
  participant DB as AppDatabase

  App->>Sync: refreshFromServer(reason)
  Sync->>Fn: get-sync-local-db
  Fn-->>Sync: assets, holdings, cash_accounts, transaction_events, transaction_lines
  Sync->>DB: replaceLocalSyncData(payload)
  Sync->>Fn: get-portfolio-snapshots
  Fn-->>Sync: snapshots + detail rows
  Sync->>DB: importRemotePortfolioSnapshots(rows)
```

현재 core payload는 `payload_version == 4`, `schema_mode == ledger_only_delta`를 기대합니다.

## Push Flow

```mermaid
sequenceDiagram
  participant UI as User action
  participant DB as AppDatabase
  participant Sync as SyncService
  participant Fn as sync-local-db
  participant PG as Supabase Postgres

  UI->>DB: create/update/delete local row
  DB->>DB: mark dirty and recalculate ledger state
  UI->>Sync: syncInBackground or syncNow
  Sync->>DB: buildDirtySyncPayload
  Sync->>Fn: invoke with payload
  Fn->>PG: upsert rows by user_id + client_id
  Fn-->>Sync: ok
  Sync->>DB: mark payload as synced
```

## Snapshot Flow

스냅샷은 특정 날짜의 포트폴리오 상태를 저장합니다.

- 로컬에서는 서버에서 받은 스냅샷을 저장합니다. 거래를 등록해도 기기에서 스냅샷을 자동 생성하지 않습니다.
- 원격 생성: `create-portfolio-snapshot`
- 원격 조회: `get-portfolio-snapshots`
- 상세 데이터: 자산군, 보유 종목, 현금 계좌, 메모

캘린더의 거래 표시와 상세 화면의 거래 내역은 같은 날짜의 원장 행을 기준으로 합니다. 숨김 설정과 사용 종료 여부를 반영하며 종목 이동·합치기도 포함합니다. 스냅샷이 저장되지 않은 날에도 거래 내역을 볼 수 있습니다. 이때 자산 평가액이나 증감을 추정하지 않습니다.

최근 migration `20260523120000_add_snapshot_client_references.sql`는 스냅샷 상세 row에 `asset_client_id`, `holding_client_id`, `cash_account_client_id`를 추가해 서버 id가 달라도 클라이언트 참조를 복원할 수 있게 합니다.

### Snapshot Calculation Rules

스냅샷과 메인 대시보드는 같은 평가손익 기준을 사용해야 합니다. 스냅샷은 특정 시점의 표시 대상 포트폴리오를 저장하는 값이며, 서버/로컬/프론트 표시 로직은 아래 규칙을 기준으로 맞춥니다.

#### 1. Snapshot Scope

로컬 스냅샷 생성 대상은 사용자의 현재 표시 대상 자산입니다. Supabase 원격 스키마와 Edge Function은 숨김 상태를 저장하거나 필터링하지 않으며, 숨김 적용은 프론트엔드 로컬 DB에서만 수행합니다.

| row | 포함 조건 | 제외 조건 |
| --- | --- | --- |
| 자산 | 로컬 `deleted_at is null`, 로컬 `hidden = false` | 숨김 자산, 삭제 자산 |
| 보유 종목 | 자산이 포함 대상이고 로컬 `hidden = false`, `quantity > 0` | 숨김 종목, 수량 0 종목 |
| 현금 계좌 | 자산이 포함 대상이고 로컬 `hidden = false` | 숨김 현금 계좌 |

자식 row가 있는 자산에서 모든 자식 row가 제외되면 해당 자산의 평가금액과 매입금액은 `0`으로 둡니다. 이 경우 `asset.value`로 fallback하지 않습니다. 자식 row가 전혀 없는 자산만 `asset.value`를 fallback 값으로 사용합니다.

#### 2. Currency Rules

모든 스냅샷 금액은 KRW 기준으로 저장합니다.

| 통화 | 처리 |
| --- | --- |
| `KRW` | 금액 그대로 사용 |
| `USD` 등 외화 | 스냅샷 생성 시점의 `exchange_rate`로 KRW 환산 |

보유 종목의 `average_price`는 KRW 원가로 저장되어 있으므로 매입금액에는 환율을 다시 적용하지 않습니다. 외화 종목의 현재가는 외화 기준이므로 평가금액 계산 때만 스냅샷 환율을 적용합니다.

**환율을 확인할 수 없는 경우**

- 현재 USD 평가와 배당·이자 원화 합산은 마지막으로 저장한 USD/KRW 환율을 사용합니다. 기록 시각이 없거나 미래인 값, 7일을 넘긴 값, 초기 예시 데이터, 유한하지 않거나 1 이하인 값은 사용하지 않습니다. 과거 거래의 원가와 유효한 스냅샷의 당시 환율은 보존합니다.
- 잔액이 있는 표시 대상 달러 자산의 환율을 확인할 수 없으면 홈에 건수와 달러 평가액을 표시합니다. 원화 총액과 손익은 환율이 복구된 뒤 계산합니다. 숨김 자산과 잔액이 0인 계좌는 표시 합계를 막지 않습니다.
- 배당·이자 화면은 숨긴 자산군, 종목, 계좌를 제외하고 통화별 수입을 먼저 합산합니다. 전체 기간 원화 환산에는 최신 저장 환율을 적용하며, 환율을 확인할 수 없을 때도 원통화 내역을 유지합니다. 원장 자체의 거래 범위는 바꾸지 않습니다.
- 서버가 환율을 구하지 못하면 달러 보유분이 있는 사용자의 스냅샷 쓰기를 통째로 보류합니다. 나머지 사용자는 계속 처리하고 응답에 `missing_fx_user_count`와 사용자별 보류 사유를 포함합니다. 재시도 전 환율 공급 상태를 확인합니다.
- 전일·전월 총자산 증감은 각 시점에 표시되는 전체 잔액의 차이로 입출금을 포함합니다. 이전 잔액이 0이면 증감률은 생략합니다. 투자 수익률을 계산하는 경로는 외부 입출금을 보정하며 내부 이체와 매수 결제는 외부 입출금에서 제외합니다.

#### 3. Row-Level Formulas

| 대상 | 평가금액 | 매입금액 | 평가손익 |
| --- | --- | --- | --- |
| 보유 종목 | `quantity x current_price`의 KRW 환산액 | `quantity x average_price` | 평가금액 - 매입금액 |
| 현금 계좌 | 잔액의 원화 환산액 | 잔액의 원화 환산액 | `0` |
| 자식 row 없는 자산 | `asset.value` 파싱값 | `asset.value` 파싱값 | `0` |

보유 종목 규칙은 다음과 같습니다.

```text
holding purchaseAmount = quantity * averagePrice
holding valuationAmount = KRW-converted(quantity * currentPrice)
holding profitAmount = valuationAmount - purchaseAmount
holding profitRate = purchaseAmount == 0 ? 0 : profitAmount / purchaseAmount * 100
```

현금 계좌 규칙은 다음과 같이 고정합니다.

```text
cash valuationAmount = KRW-converted balance
cash purchaseAmount = KRW-converted balance
cash profitAmount = 0
cash profitRate = 0
```

외화 현금의 원화 환산액은 환율에 따라 변할 수 있지만, 그 차이는 투자 평가손익으로 보지 않습니다. 따라서 스냅샷 생성, 스냅샷 상세, 메인 대시보드, 분석 차트는 현금 평가손익을 항상 `0`으로 다루어야 합니다.

#### 4. Asset-Level Formulas

자산군 snapshot item은 포함된 보유 종목과 현금 계좌의 합계입니다.

```text
asset totalPurchaseAmount = sum(holding purchaseAmount) + sum(cash purchaseAmount)
asset totalValuationAmount = sum(holding valuationAmount) + sum(cash valuationAmount)
asset profitAmount = totalValuationAmount - totalPurchaseAmount
asset profitRate = totalPurchaseAmount == 0 ? 0 : profitAmount / totalPurchaseAmount * 100
asset holdingCount = included holding count + included cash account count
```

자산의 alias가 비어 있지 않으면 snapshot 표시명은 alias를 사용하고, 비어 있으면 title을 사용합니다.

#### 5. Snapshot Header Formulas

스냅샷 header는 저장된 자산군 item의 합계로만 계산합니다. header를 직접 별도 로직으로 계산하지 않습니다.

```text
snapshot totalPurchaseAmount = sum(snapshot item totalPurchaseAmount)
snapshot totalValuationAmount = sum(snapshot item totalValuationAmount)
snapshot profitAmount = totalValuationAmount - totalPurchaseAmount
snapshot profitRate = totalPurchaseAmount == 0 ? 0 : profitAmount / totalPurchaseAmount * 100
```

DB 보정이나 import 이후에도 header와 item 합계는 항상 일치해야 합니다.

```text
snapshot.total_purchase_amount == sum(items.total_purchase_amount)
snapshot.total_valuation_amount == sum(items.total_valuation_amount)
snapshot.profit_amount == snapshot.total_valuation_amount - snapshot.total_purchase_amount
```

#### 6. Display Consistency Rules

메인 대시보드, 스냅샷 상세, 분석 차트는 같은 계산 원칙을 사용합니다.

- 총자산은 표시 대상 자산의 평가금액 합계입니다.
- 평가손익은 `총 평가금액 - 총 매입금액`입니다.
- 현금은 총자산에 포함하지만 평가손익에는 영향을 주지 않습니다.
- 숨김 자산/숨김 종목/숨김 현금 계좌는 프론트엔드 로컬 표시 기준 합계에서 제외합니다.
- 총자산 증감은 두 시점의 표시 잔액 차이이며 입출금을 포함합니다.

#### 7. 기간별 상세와 분석

- 종목과 현금 상세는 설정한 월 기준일 중 오늘보다 앞선 마지막 기준일을 사용합니다. 일별 비교에는 어제까지 최근 7일 이내의 마지막 스냅샷을 사용합니다. 날짜를 함께 표시하고 어제 기록이 아니면 ‘최근 기록’으로 안내합니다. 계좌나 종목은 같은 통화와 고유 식별자로 찾고 이름만 같은 항목으로 대체하지 않습니다.
- 종목의 매매·평가 손익은 거래 통화로 ‘현재 평가액 − 기준일 평가액 + 매도대금 − 매수대금’을 계산합니다. 기준일 마감 후부터 오늘까지의 거래만 반영합니다. 외화 기준가 복원에는 당시 환율을 쓰고 배당, 비용, 환차손익은 제외합니다. 기간 수익률은 손익을 기준일 평가액과 기간 매수대금의 합으로 나누어 표시합니다. 단방향 이동만 있으면 양쪽 시점에 계속 보유한 수량의 가격 변동만 계산합니다. 이동과 매매가 섞이거나 수량이 맞지 않으면 계산을 보류합니다.
- 현금은 현금 계좌 스냅샷의 원통화 잔액에 당시 환율을 적용해 현재 원화 잔액과 비교합니다. 잔액 증감에는 입출금을 포함합니다. 기준 잔액 대비 수익률은 (기준일 원금의 환율 변동분 + 기간 이자의 현재 원화 가치) ÷ 기준일 원화 잔액으로 계산하며 기준 잔액이 0 이하이면 표시하지 않습니다. 현금 자산군은 표시 중인 계좌별 이자와 환율 변동분을 원화로 합산해 기준일 원화 잔액 합계로 나눕니다. 계좌별 기준 잔액을 확인할 수 없으면 자산군 증감률을 수익률로 대체하지 않습니다. 해당 기간 입금된 이자는 원통화로 별도 표시합니다. 직접 잔고 수정은 기존 거래를 유지한 채 기준 잔고를 조정합니다.
- 배당·이자 월평균은 첫 수령월부터 마지막 수령월까지 양 끝 달을 포함해 계산합니다. 사이에 수령 기록이 없는 달은 0원으로 봅니다. 최근 12개월은 이번 달을 포함하며 첫 수령월 이전은 표시하지 않습니다.
- 연도별 증감은 해당 연도 최초·최종 표시 가능 기록을 사용합니다. 월별 대표값은 월 기준일 기록을 우선하고 없으면 해당 월 마지막 기록을 씁니다. 자산별 평균은 그 자산의 대표값이 있는 달만 분모에 넣습니다. 기록 누락과 실제 0원 잔액을 구분합니다.

관련 보정 내역은 현재 구현, 테스트, Supabase migration, 그리고 필요한 경우 `docs/reports/implementation_history.md`에 짧게 기록합니다.

### Snapshot Client Reference Rules

스냅샷 상세 row는 서버 DB id와 함께 stable `client_id` 참조를 저장합니다. 멀티 디바이스 sync나 로컬 DB 재생성 뒤에는 같은 자산/보유/현금 계좌라도 local integer id가 달라질 수 있으므로, 앱은 원격 스냅샷을 import할 때 client reference를 우선 사용합니다.

| 상세 row | server id | stable reference |
| --- | --- | --- |
| `daily_portfolio_snapshot_items` | `asset_id` | `asset_client_id` |
| `daily_portfolio_snapshot_holding_items` | `asset_id`, `holding_id` | `asset_client_id`, `holding_client_id` |
| `daily_portfolio_snapshot_cash_accounts` | `asset_id`, `cash_account_id` | `asset_client_id`, `cash_account_client_id` |

처리 순서는 다음과 같습니다.

1. `create-portfolio-snapshot`는 asset, holding, cash account를 조회할 때 `client_id`도 함께 읽고 snapshot detail payload에 저장합니다.
2. `get-portfolio-snapshots`는 위 client reference 필드를 앱에 반환합니다.
3. `AppDatabase.importRemotePortfolioSnapshots()`는 local table의 `client_id -> id` map을 먼저 만들고, 원격 detail row의 client reference가 있으면 local id로 remap합니다.
4. client reference가 비어 있거나 local 매칭이 없으면 기존 server id 필드를 fallback으로 사용합니다.

이 규칙 덕분에 원격 snapshot detail이 오래된 server id를 들고 있거나, 로컬에서 더미 row 생성 뒤 sync restore가 일어나도 표시용 스냅샷/보유 종목 상세가 현재 local row와 다시 연결됩니다.

## Market Data And Caches

`MarketDataService`는 다음 정보를 갱신합니다.

- 국내 주식: KIS quote API
- 해외 주식: KIS overseas quote API
- 펀드/ETF: KIS fund quote API
- 코인: ticker URL template
- USD/KRW: 환율 API

뉴스와 AI 기능은 서버에서 데이터를 가져오고, 앱은 로컬 캐시를 함께 사용합니다.

| 기능 | 앱 서비스 | Edge Function | 로컬 캐시 |
| --- | --- | --- | --- |
| 시장 뉴스 요약 | `MarketNewsSummaryService` | `get-market-news-summary` | `MarketNewsCaches` |
| 종목 뉴스 요약 | `CompanyNewsSummaryService` | `get-user-company-news-summaries` | `CompanyNewsCaches` |
| 포트폴리오 진단 | `PortfolioDiagnosisService` | `get-portfolio-diagnosis` | portfolio diagnosis cache |

## 진단과 투자성과 표시 기준

- 그룹 비중은 표시 중인 총자산 기준이다. 종목 비중은 현금을 빼고 종목 병합과 같은 식별 조건으로 계좌 간 평가액을 합산한 뒤 총자산으로 나눈다. 진단과 투자성과 분석은 같은 표시 범위의 스냅샷에서 외부 입출금과 숨김 자산 경계 이동을 보정해 낙폭을 계산한다. 고점 대비 최근 낙폭의 기준일은 마지막 스냅샷 날짜다.
- 상위 3종목의 합산 비중은 오늘 이전의 마지막 비교 가능한 스냅샷과 대조한다. 당시 종목을 식별하거나 상세 금액을 대조할 수 없으면 변화량을 생략한다. 그룹별 HHI는 현금을 제외한 상품 비중(%)의 제곱합이며 ETF 내부 종목은 분해하지 않는다.
- 포트폴과 진단은 잔액이 0원인 그룹까지 포함한다. 표시 그룹의 목표 합계가 100%일 때만 조정 금액을 계산한다. 시세나 환율이 누락되면 조정과 AI 해설을 보류한다. 진단 요약은 최대 목표 차이 5%p 이상 또는 단일 종목 35% 이상일 때 해당 항목을 표시한다.
- AI 진단은 계정별로 보관한다. 새 저장본의 `cached_at`에는 서버의 `generated_at`을 기록한다. 기기에서는 AI 요청 입력의 SHA-256 요약값과 생성 시각을 확인한다. 재요청 시 기기 캐시를 건너뛰며 서버에서는 48시간 이내에 같은 계정에서 생성된 동일한 정규화 입력의 결과만 재사용한다. 입력 일치를 확인할 수 없는 이전 저장본은 표시하지 않는다. 실패하거나 더 오래된 결과가 오면 기존 저장본과 시각을 유지한다.
- 홈 시세는 종목별 마지막 정상 가격과 수신 시각을 표시한다. 이번 조회에서 확인되지 않은 종목, 시각이 없는 종목, 수신 후 7일 이상 지난 종목, 가격이 없는 종목을 먼저 표시한다. 7일은 화면 안내 기준이며 저장가를 폐기하는 기한이 아니다. 재시작 시 서버 확인 전에는 저장가로 표시한다.
- 순 투자성과는 실현손익과 미실현손익 변화, 수입을 더하고 수수료와 세금을 뺀 값이다. 총자산 변화와 대조할 때는 외부 순입출금과 숨김 자산 경계 이동을 별도로 반영한다. 시작 전날 또는 종료일 잔액이 없으면 대조를 보류하고, 중간에 빠진 스냅샷은 날짜 구간으로 표시한다.

## Safe Change Checklist

DB나 동기화 코드를 바꿀 때는 아래를 함께 확인하세요.

- Drift table과 generated code 갱신이 필요한가?
- Supabase migration이 필요한가?
- `buildDirtySyncPayload()`와 `replaceLocalSyncData()`가 새 필드를 처리하는가?
- Edge Function의 payload version 또는 schema mode 변경이 필요한가?
- soft delete와 dirty flag 처리에 누락이 없는가?
- 기존 테스트에 거래/동기화 케이스를 추가해야 하는가?
