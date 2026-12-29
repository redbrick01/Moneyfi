# Supabase CLI Runbook

MONEYFY 프로젝트에서 Supabase CLI로 원격 Supabase 프로젝트를 관리할 때 사용하는 절차입니다.

## 현재 연결 정보

- Supabase project ref: `oeweumxfabobwlhzrzqk`
- Supabase project name: `Moneyfi`
- Dashboard: `https://supabase.com/dashboard/project/oeweumxfabobwlhzrzqk`
- Flutter client config: `assets/config.json`
- Local Supabase config: `supabase/config.toml`

비밀키 값은 문서에 기록하지 않습니다. 원격 secret 값은 Supabase CLI나 Dashboard에서 이름만 확인합니다.

## 1. 프로젝트 전용 CLI 설치

저장소 루트에서 실행한다. Node.js와 npm이 필요하다. 전역 CLI와 별개로
`tools/supabase-cli/package-lock.json`에 고정한 3.6.0을 사용한다.

```bash
npm ci --prefix tools/supabase-cli --ignore-scripts
./scripts/supabase --version
```

[v3 전환 안내](https://supabase.com/docs/guides/local-development/cli/migrating-to-v3)에 따라 로컬 메일 서버 설정은 `[local_smtp]`를 사용한다.
v3의 DB 명령은 로컬이 기본이다. 원격 작업 전에 대상이 Moneyfi인지 확인한다.
기존 전역 v2.100.1은 새 설정과 호환되지 않을 수 있다.

## 2. 로그인

최초 1회 또는 토큰 만료 시 로그인합니다.

```bash
./scripts/supabase login
```

토큰은 채팅이나 문서에 남기지 않습니다.

## 3. 프로젝트 링크

로컬 프로젝트 루트에서 실행합니다.

```bash
./scripts/supabase link --project-ref oeweumxfabobwlhzrzqk
```

연결 확인:

```bash
cat supabase/.temp/linked-project.json
./scripts/supabase projects list
```

`supabase/.temp/`는 로컬 메타데이터이므로 `.gitignore`에 포함합니다.

## 4. DB Migration 상태 확인

로컬/원격 migration 이력을 확인합니다.

```bash
./scripts/supabase migration list --remote
```

이력 양쪽의 버전이 일치하는지 확인한다. 이력이 같아도 운영 설정에 차이가 있을 수 있다.

원격 DB와 로컬 migration 사이 drift 확인:

```bash
./scripts/supabase db diff --from=migrations --to=remote --schema public
```

출력 SQL이 없으면 public schema 기준 drift가 없는 상태입니다.

## 5. DB 변경 적용

새 DB 변경은 반드시 새 migration으로 만듭니다.

```bash
./scripts/supabase migration new migration_name
```

생성된 SQL 파일을 수정한 뒤, 적용 전 상태를 확인합니다.

```bash
./scripts/supabase migration list --remote
```

운영 DB에 적용할 목록을 먼저 확인한다.

```bash
./scripts/supabase db push --remote --dry-run
```

검토 후 적용한다.

```bash
./scripts/supabase db push --remote
```

주의: 운영 DB에 적용되는 명령입니다. `db push` 전에 migration 내용을 반드시 확인합니다.

## 6. Secrets 확인

secret 값은 출력되지 않고 이름과 digest만 나옵니다.

```bash
./scripts/supabase secrets list
```

현재 Edge Functions에서 사용하는 주요 secret 이름:

```text
SUPABASE_URL
SUPABASE_ANON_KEY
SUPABASE_SERVICE_ROLE_KEY
SUPABASE_DB_URL
OPENAI_API_KEY
FINNHUB_API_KEY
KIS_APP_KEY
KIS_APP_SECRET
```

선택 secret:

```text
CRON_SECRET
OPENAI_MODEL
KIS_BASE_URL
KIS_STOCK_QUOTE_PATH
KIS_STOCK_QUOTE_TR_ID
KIS_OVERSEAS_STOCK_QUOTE_PATH
KIS_OVERSEAS_STOCK_QUOTE_TR_ID
KIS_FUND_QUOTE_PATH
KIS_FUND_QUOTE_TR_ID
COINONE_TICKER_URL_TEMPLATE
USD_KRW_RATE_URL
```

secret 설정:

```bash
./scripts/supabase secrets set KEY=value
```

관리자 키인 `SUPABASE_SERVICE_ROLE_KEY`는 Flutter 앱이나 문서에 넣지 않습니다.

## 7. Edge Functions 상태 확인

```bash
./scripts/supabase functions list
```

모든 함수가 `ACTIVE`인지 확인합니다. 2026-05-23 확인 기준 아래 함수가 모두 `ACTIVE`입니다.

현재 함수 목록:

```text
create-portfolio-snapshot
fetch-company-news
fetch-market-news
get-market-news-summary
get-portfolio-diagnosis
get-portfolio-snapshots
get-sync-local-db
get-user-company-news-summaries
summarize-company-news
summarize-market-news
sync-local-db
update-holding-prices
```

## 8. Edge Functions 로컬 검사

Deno 설치 확인:

```bash
deno --version
```

설치되어 있지 않으면:

```bash
brew install deno
```

타입 검사:

```bash
deno check supabase/functions/*/index.ts
```

포맷 검사:

```bash
deno fmt --check supabase/functions
```

포맷 적용:

```bash
deno fmt supabase/functions
```

## 9. Edge Functions 배포

전체 배포:

```bash
./scripts/supabase functions deploy --use-api --jobs 1
```

일부 함수만 배포:

```bash
./scripts/supabase functions deploy sync-local-db get-sync-local-db --use-api --jobs 1
```

배포 후 확인:

```bash
./scripts/supabase functions list
```

쓰기/외부 API 호출 함수는 실제 호출 시 DB 변경이나 외부 API 사용이 발생할 수 있습니다. smoke test는 읽기 함수 위주로 진행합니다.

## 10. 안전한 Smoke Test

아래 테스트는 쓰기 작업을 피하는 확인용입니다. 실제 anon key는 `assets/config.json`에서 확인합니다.

Market summary 조회:

```bash
curl -sS \
  -H "apikey: ANON_KEY" \
  -H "Authorization: Bearer ANON_KEY" \
  "https://oeweumxfabobwlhzrzqk.supabase.co/functions/v1/get-market-news-summary?category=general"
```

Portfolio snapshots 조회, fake user:

```bash
curl -sS \
  -H "apikey: ANON_KEY" \
  -H "Authorization: Bearer ANON_KEY" \
  "https://oeweumxfabobwlhzrzqk.supabase.co/functions/v1/get-portfolio-snapshots?user_id=00000000-0000-0000-0000-000000000000&limit=1"
```

권한 확인:

```bash
curl -sS \
  -H "apikey: ANON_KEY" \
  -H "Authorization: Bearer ANON_KEY" \
  "https://oeweumxfabobwlhzrzqk.supabase.co/rest/v1/api_tokens?select=provider&limit=1"
```

정상적으로 잠긴 상태라면 `permission denied for table api_tokens`가 나옵니다.

## 11. Flutter 검사

프론트 전체 정적 분석:

```bash
flutter analyze
```

전체 테스트:

```bash
flutter test
```

## 12. 현재 DB 보안 기준

현재 적용된 보안 migration:

```text
supabase/migrations/20260521050000_harden_public_permissions.sql
```

핵심 정책:

- `api_tokens`는 `anon`, `authenticated` 접근 차단
- 뉴스/요약/환율 테이블은 public read-only
- 공개 테이블 insert/update/delete는 차단
- `recompute_asset_metrics` 공개 실행 권한 제거
- 새 public 객체에 `anon/authenticated`가 자동으로 `ALL` 권한을 받지 않도록 default privileges 정리

## 13. 추천 작업 순서

평소 점검 순서:

```bash
flutter analyze
flutter test
deno fmt --check supabase/functions
deno check supabase/functions/*/index.ts
./scripts/supabase migration list --remote
./scripts/supabase db diff --from=migrations --to=remote --schema public
./scripts/supabase functions list
./scripts/supabase secrets list
```

배포가 필요한 경우:

```bash
./scripts/supabase db push --remote
./scripts/supabase functions deploy --use-api --jobs 1
```

`db push`와 `functions deploy`는 작업의 마지막 검증 단계에서만 실행해야 하는 명령이 아닙니다. schema 변경과 Edge Function 코드가 함께 맞물려 다음 검증이나 구현을 진행하려면 작업 중간에도 실행할 수 있습니다. 다만 원격 변경을 일으키므로 해당 변경 batch의 로컬/자동 검증이 완료된 이후에만 허용합니다. 적용 전에는 migration 목록, 배포할 함수 목록, 검증 결과를 확인하고, 적용 후에는 `./scripts/supabase migration list --remote`, `./scripts/supabase functions list`, 필요한 `./scripts/supabase db query --remote --read-only`로 결과를 확인합니다.

`db push`는 운영 DB 변경이므로 functions 배포보다 더 조심해서 실행합니다. 필요한 경우 Supabase CLI로 원격 schema, migration 이력, Edge Function 상태, catalog, 제한된 운영 데이터를 확인할 수 있지만, 목적에 필요한 최소 정보만 조회하고 secret/connection string/불필요한 개인정보는 기록하지 않습니다.

## 14. 요청 추적과 디스크 I/O 확인

Flutter 콘솔의 `[supabase]` 로그에서 `sb-request-id`를 복사한다. 앱이 호출하는 Edge Function 7개에서 HTTP 400 이상이거나 응답 헤더 수신까지 2초 이상 걸릴 때 기록한다. 전송 오류나 헤더가 없는 응답은 ID가 없을 수 있다. 기존 `quote_stages.rpc_requests[].request_id`는 시세 조회 내부 RPC에 해당한다.

```bash
./scripts/trace_supabase_request.sh '<sb-request-id>'
./scripts/supabase db query --remote=oeweumxfabobwlhzrzqk --read-only --file supabase/diagnostics/disk_io.sql
```

- 첫 명령은 최근 24시간의 서비스명과 시각만 반환한다. Moneyfi의 `request_id`와 [Connected Logs](https://supabase.com/blog/connected-logs-find-the-root-cause-faster)의 `request.sb.request_id`를 모두 검색한다. 상세 내용은 대시보드에서 해당 요청의 Timeline을 확인한다.
- 두 번째 명령은 누적 블록 활동 상위 20개를 반환한다. 경고 전후에 `stats_reset`이 같은 표본에서 동일한 `queryid`의 차이를 비교한다. 상위 목록에 없는 값은 0으로 간주하지 않는다. 변경된 버퍼 수나 WAL 바이트는 물리 디스크 사용량과 다르다. [Database 보고서](https://supabase.com/dashboard/project/oeweumxfabobwlhzrzqk/observability/database)의 Disk IO Balance, IOPS, 처리량을 같은 시간대와 대조한다.
- 시세 작업 이름에 10분이 남아 있지만 실제 주기는 5분이다. 20261217032621 마이그레이션은 재구축 시 1분 주기로 복원되는 것을 방지한다.
- MCP 진단은 Moneyfi 프로젝트로 한정하고 원문 로그와 사용자 데이터 대신 집계를 요청한다. [OAuth 프로젝트 범위 설정](https://supabase.com/blog/scoped-access-for-supabase-mcp)은 연결 앱에서 지원해야 하며 기존 연결에 자동으로 적용되지 않는다.

## 15. 시세 조회와 정기 갱신 장애 확인

`update-holding-prices` v56부터 DB 조회는 시도당 8초, 시세 저장·잠금·커서 변경은 12초를 허용한다. 함수의 기존 115초 제한이 우선한다. 일시적인 조회 오류는 페이지 수와 관계없이 함수 호출당 한 번만 재시도한다. 쓰기 요청은 응답을 받지 못해도 DB에서 완료됐을 수 있으므로 자동으로 다시 보내지 않는다.

| 정기 갱신 결과 | 확인할 내용 |
| --- | --- |
| HTTP 200 | 정상 완료 또는 중복 갱신 건너뜀. `skipped_reason` 확인 |
| HTTP 207 | `ok=false`, `outcome=partial_failure`. 일부만 실패했으므로 `failures`와 다음 주기 결과를 함께 확인 |
| HTTP 500 | 전체 실패 또는 처리 중 예외. 같은 시각의 `quote_db_failure`와 `quote_request` 확인 |

HTTP 2xx 전체를 성공으로 집계하면 부분 실패가 빠진다. 아래 명령은 최근 24시간의 HTTP 상태별 호출 수를 표시한다.

```bash
./scripts/supabase logs --remote=oeweumxfabobwlhzrzqk --since 24h --output-format json --sql "
select log_attributes['version'] as version, log_attributes['response.status_code'] as status, count() as calls
from logs where source='function_edge_logs'
  and log_attributes['request.pathname']='/functions/v1/update-holding-prices'
group by version, status order by version, status"
```

`quote_db_failure`는 시도 단위 로그다. `retry=true`가 있어도 최종 응답이 성공일 수 있다. `operation`이 `apply`일 때는 저장 결과를 확인하고, `cursor_read`와 `cursor_write`는 같은 RPC를 호출하므로 구분한다. 이전 버전의 HTTP 200 응답은 `holding_quote_refresh`의 `failures`도 확인한다.

## 16. 시세 지연 점검

저장소 루트에서 `python3 -B scripts/quote_health.py`를 실행한다. CLI 인증이 필요하다. 최근 24시간의 시세 함수 HTTP 상태별 건수와 v57부터 기록하는 `quote_db_timing`을 집계한다. 원문을 파일에 저장하지 않는다.

- `during_refresh`는 서버에서 조회를 시작한 순간 정기 갱신이 진행 중인 경우다. `outside_refresh`에는 갱신 직전 시작한 조회도 포함된다. 두 그룹의 표본 수, 인증 시간, DB 대기 시간과 전체 P95를 함께 비교한다. 시간대와 시장 상황에 따라 차이가 생길 수 있다.
- `db_attempts`는 시세 DB 작업별 SDK 호출 시간이다. 네트워크와 응답 처리를 포함한다. 순수 SQL 실행 시간과 다르다. `total`은 잠금 해제까지 포함하므로 이전 `quote_request`와 비교할 때는 기존 로그의 `elapsed_ms`도 확인한다.
- HTTP 건수에는 상세 조회 등 다른 모드도 포함된다. 시세 시간 표본은 read와 refresh만 최대 1,000건까지 집계한다. 배포 직후와 로그 보관 경계에서는 집계 기간이 다를 수 있다. `io_cumulative`는 같은 `stats_reset`과 `queryid`끼리만 차이를 비교한다.

## 17. 시세 함수 인증 오류 구분

`update-holding-prices`의 사용자 인증은 10초 안에 완료되어야 한다. 보유 시세 조회는 `getUser`, 주식 상세는 기존 `getClaims` 검증과 세션 확인을 유지한다. 정기 갱신의 Cron 인증 경로는 그대로다.

- HTTP 401은 토큰 누락 또는 인증 거절, 403은 요청한 사용자와 인증된 사용자가 다른 경우 등에 반환된다.
- 인증 지연이나 인증 서버 장애는 HTTP 503과 `auth_unavailable`로 반환한다. `quote_auth_unavailable` 로그에서 `timeout`, `upstream`, `configuration`을 구분한다. 인증 실패 시 보유 시세 DB 조회로 넘어가지 않는다.
- Flutter의 보유 시세 조회는 응답 대기를 20초로 제한한다. 시간 초과 뒤 도착한 응답은 적용하지 않는다. 자동 조회가 실패하거나 재시도를 기다리는 동안에는 누락 종목별로 추가 요청하지 않는다. 수동 조회에서도 401·403·503 또는 시간 초과 시 종목별 복구를 생략한다.
- 앱의 자동 보유 시세 조회가 연속 실패하면 각 요청을 시작한 시각부터 2분, 4분, 8분, 이후 15분을 기다린 뒤 다음 폴링에서 재시도한다. 수동 새로고침은 대기 중에도 가능하다. 전체 조회 성공, 계정 전환, 캐시 초기화 시 대기를 해제한다.
- 서버의 시세 Cron은 5분마다 실행한다. `update-holding-prices` v59부터 같은 가격의 확인 시각은 약 한 시간에 한 번만 갱신한다. 예약 실행 오차를 고려해 59분부터 저장한다. 최초 수신, 가격 변경, 종가 확인에는 대기 시간을 적용하지 않는다. `holding_quote_refresh` 로그에서 `deferredChecks`와 `updatedCount`, `failures`를 함께 확인한다.

## 18. 채팅 워커의 대기열 조회

`tools/rag-chat-worker`는 기존 Node 워커를 교체하거나 기존 답변 처리기와 연결해서 사용한다. 앱에서 이 도구를 실행하지 않는다. `rag_chat_requests`의 Realtime INSERT 알림으로 대기열을 확인하고, 작업은 항상 `claim_rag_chat_request`로 할당받는다. 접속 직후와 재연결 시 밀린 요청을 처리한다. 알림 연결 중에는 5분마다, 연결이 끊겨 있으면 1분마다 누락을 확인한다. DB 오류 후에는 1분, 2분, 4분, 최대 5분 간격으로 재시도한다.

1. 워커 호스트에서 Node 22.5 이상과 기존 답변 처리기 `Moneyfy_Reddit/src/rag-chat.js`의 `answerRagChat`을 확인한다. 배포본에서 별도 답변 처리기나 뉴스 검색을 사용한다면 그 처리기를 유지하고 `startQueue(db, processNext)`에 연결한다. `processNext`는 한 건을 처리하면 true, 대기열이 비었으면 false를 반환하고 DB 오류는 호출자에 전달한다.
2. `tools/rag-chat-worker` 디렉터리에서 `npm ci --ignore-scripts`와 `npm test`를 실행한다. 기본 실행 파일은 워커 전용 환경변수 `SUPABASE_URL`, `SUPABASE_SERVICE_ROLE_KEY`와 기존 모델 및 DB 설정을 사용한다. 별도 경로를 쓰면 `MONEYFY_REDDIT_DIR`을 해당 프로젝트의 절대 경로로 지정한다. 서비스 키는 Flutter 앱과 저장소에 넣지 않는다.
3. 기존 워커가 현재 답변을 마친 뒤 기존 실행 항목을 중지하고 새 실행 항목 하나만 시작한다. 기본 처리기의 명령은 `npm start`다. 장애 시 새 항목을 중지하고 기존 명령으로 되돌린다. 두 프로세스를 함께 실행하면 이전 30초 폴링이 계속된다.
4. 새 질문이 없는 30분 동안 `edge_logs`의 `/rest/v1/rpc/claim_rag_chat_request` 요청이 안정적인 연결에서 약 6회인지 확인한다. 시작과 재연결 시에는 추가 요청이 생긴다. 질문 본문이나 답변은 로그에 남기지 않는다.
