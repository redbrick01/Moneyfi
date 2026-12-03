import { createClient, type SupabaseClient } from "npm:@supabase/supabase-js@2";

import { authenticateUser } from "../_shared/auth.ts";
import {
  kisProviderErrorCode,
  kisTokenExpiresAt,
  shouldRefreshKisToken,
} from "../_shared/kis_auth_response.ts";
import {
  defaultCoinoneTickerTemplate,
  fetchCoinoneTicker,
  isCoinMarketMode,
  readCoinMarket,
} from "../_shared/coinone_market_data.ts";
import {
  isMarketDetailMode,
  readDailyCloseRows,
  readMarketDetail,
} from "../_shared/kis_market_details.ts";
import {
  type StockQuotePlan,
  stockMarket,
  stockQuotePlan,
} from "../_shared/market_sessions.ts";
import { fetchAllRows } from "../_shared/paginated_rows.ts";

type AssetType = "주식" | "코인" | "현금" | "펀드" | string;

type HoldingRow = {
  id: string | number;
  client_id: string | null;
  user_id: string;
  asset_type: AssetType;
  symbol: string;
  currency_code: string;
  exchange_code: string;
  deleted_at: string | null;
  current_price: number | null;
  market_updated_at: string | null;
};

const SUPABASE_URL = Deno.env.get("SUPABASE_URL") ?? "";
const SUPABASE_SERVICE_ROLE_KEY = Deno.env.get("SUPABASE_SERVICE_ROLE_KEY") ??
  "";

const KIS_BASE_URL = Deno.env.get("KIS_BASE_URL") ??
  "https://openapi.koreainvestment.com:9443";
const KIS_APP_KEY = Deno.env.get("KIS_APP_KEY") ?? "";
const KIS_APP_SECRET = Deno.env.get("KIS_APP_SECRET") ?? "";
const KIS_STOCK_QUOTE_PATH = Deno.env.get("KIS_STOCK_QUOTE_PATH") ??
  "/uapi/domestic-stock/v1/quotations/inquire-price";
const KIS_STOCK_QUOTE_TR_ID = Deno.env.get("KIS_STOCK_QUOTE_TR_ID") ??
  "FHKST01010100";
const KIS_OVERSEAS_STOCK_QUOTE_PATH =
  Deno.env.get("KIS_OVERSEAS_STOCK_QUOTE_PATH") ??
    "/uapi/overseas-price/v1/quotations/price-detail";
const KIS_OVERSEAS_STOCK_QUOTE_TR_ID =
  Deno.env.get("KIS_OVERSEAS_STOCK_QUOTE_TR_ID") ?? "HHDFS76200200";
const KIS_FUND_QUOTE_PATH = Deno.env.get("KIS_FUND_QUOTE_PATH") ??
  "/uapi/etfetn/v1/quotations/inquire-price";
const KIS_FUND_QUOTE_TR_ID = Deno.env.get("KIS_FUND_QUOTE_TR_ID") ??
  "FHPST02400000";
const COINONE_TICKER_URL_TEMPLATE =
  Deno.env.get("COINONE_TICKER_URL_TEMPLATE") ??
    defaultCoinoneTickerTemplate;
const KIS_TOKEN_PROVIDER = "kis";

let kisAccessToken: string | null = null;
let kisAccessTokenExpiresAt: Date | null = null;
let pendingKisToken: Promise<string> | null = null;

const jsonHeaders = { "Content-Type": "application/json" };

class KisRequestError extends Error {
  constructor(
    message: string,
    readonly status: number,
    readonly providerCode: string,
  ) {
    super(message);
  }
}

function isCashLikeHolding(row: HoldingRow) {
  const symbol = row.symbol.trim().toUpperCase();
  const currency = row.currency_code.trim().toUpperCase();
  return symbol.length > 0 && symbol === currency;
}

function isUsdHolding(row: HoldingRow) {
  return row.currency_code.trim().toUpperCase() === "USD";
}

function parseNumber(value: unknown): number | null {
  if (typeof value === "number" && Number.isFinite(value)) return value;
  if (typeof value === "string") {
    const normalized = value.replaceAll(",", "").trim();
    if (!normalized) return null;
    const parsed = Number(normalized);
    return Number.isFinite(parsed) ? parsed : null;
  }
  return null;
}

function nowIso() {
  return new Date().toISOString();
}



function requireEnv(name: string, value: string) {
  if (!value) {
    throw new Error(`Missing env: ${name}`);
  }
}

function isUsableToken(token: string | null, expiresAt: Date | null) {
  return !!token && !!expiresAt && Date.now() < expiresAt.getTime() - 60_000;
}

function isKisSuccess(json: Record<string, unknown>) {
  const rtCd = typeof json.rt_cd === "string" ? json.rt_cd.trim() : "";
  if (!rtCd) return true;
  return rtCd === "0" || rtCd === "0000";
}

function kisOutput(json: Record<string, unknown>): Record<string, unknown> {
  return json.output && typeof json.output === "object"
    ? json.output as Record<string, unknown>
    : {};
}

async function loadStoredKisAccessToken(
  supabase: SupabaseClient<any>,
) {
  const { data, error } = await supabase
    .from("api_tokens")
    .select("access_token, expires_at")
    .eq("provider", KIS_TOKEN_PROVIDER)
    .maybeSingle();

  if (error) {
    throw new Error(`Failed to load stored KIS token: ${error.message}`);
  }

  if (!data?.access_token || !data?.expires_at) {
    return null;
  }

  const expiresAt = new Date(String(data.expires_at));
  if (!Number.isFinite(expiresAt.getTime())) {
    return null;
  }

  return {
    token: String(data.access_token),
    expiresAt,
  };
}

async function saveKisAccessToken(
  supabase: SupabaseClient<any>,
  token: string,
  expiresAt: Date,
) {
  const { error } = await supabase.from("api_tokens").upsert({
    provider: KIS_TOKEN_PROVIDER,
    access_token: token,
    expires_at: expiresAt.toISOString(),
    updated_at: nowIso(),
  }, {
    onConflict: "provider",
  });

  if (error) {
    throw new Error(`Failed to save KIS token: ${error.message}`);
  }
}

async function issueKisAccessToken(
  supabase: SupabaseClient<any>,
  rejectedToken?: string,
) {
  requireEnv("KIS_APP_KEY", KIS_APP_KEY);
  requireEnv("KIS_APP_SECRET", KIS_APP_SECRET);

  while (pendingKisToken) {
    const token = await pendingKisToken;
    if (token !== rejectedToken) return token;
  }
  if (kisAccessToken && kisAccessToken !== rejectedToken &&
      isUsableToken(kisAccessToken, kisAccessTokenExpiresAt)) {
    return kisAccessToken;
  }

  const request = loadOrIssueKisAccessToken(supabase, rejectedToken);
  pendingKisToken = request;
  try {
    return await request;
  } finally {
    pendingKisToken = null;
  }
}

async function loadOrIssueKisAccessToken(
  supabase: SupabaseClient<any>,
  rejectedToken?: string,
) {
  const storedToken = await loadStoredKisAccessToken(supabase);
  if (storedToken && storedToken.token !== rejectedToken &&
      isUsableToken(storedToken.token, storedToken.expiresAt)) {
    kisAccessToken = storedToken.token;
    kisAccessTokenExpiresAt = storedToken.expiresAt;
    return storedToken.token;
  }

  const response = await fetch(`${KIS_BASE_URL}/oauth2/tokenP`, {
    method: "POST",
    headers: jsonHeaders,
    body: JSON.stringify({
      grant_type: "client_credentials",
      appkey: KIS_APP_KEY,
      appsecret: KIS_APP_SECRET,
    }),
  });

  if (!response.ok) {
    // Another Edge instance may have refreshed the shared token concurrently.
    const updated = await loadStoredKisAccessToken(supabase);
    if (updated && updated.token !== rejectedToken &&
        isUsableToken(updated.token, updated.expiresAt)) {
      kisAccessToken = updated.token;
      kisAccessTokenExpiresAt = updated.expiresAt;
      return updated.token;
    }
    throw new Error(
      `KIS auth failed: ${response.status} ${await response.text()}`,
    );
  }

  const json = await response.json();
  const token = json["access_token"];
  if (typeof token !== "string" || !token) {
    throw new Error("KIS auth returned no access_token");
  }

  const expiresAt = kisTokenExpiresAt(json);
  await saveKisAccessToken(supabase, token, expiresAt);
  kisAccessToken = token;
  kisAccessTokenExpiresAt = expiresAt;

  return token;
}

async function kisGet(
  supabase: SupabaseClient<any>,
  path: string,
  trId: string,
  query: Record<string, string>,
  allowNoDailyData = false,
  rejectedToken?: string,
) {
  const token = await issueKisAccessToken(supabase, rejectedToken);
  const url = new URL(`${KIS_BASE_URL}${path}`);
  for (const [key, value] of Object.entries(query)) {
    url.searchParams.set(key, value);
  }

  const response = await fetch(url, {
    headers: {
      "content-type": "application/json; charset=utf-8",
      "authorization": `Bearer ${token}`,
      "appkey": KIS_APP_KEY,
      "appsecret": KIS_APP_SECRET,
      "tr_id": trId,
      "custtype": "P",
    },
  });

  if (!response.ok) {
    const details = await response.text();
    let providerCode = "";
    try {
      const error = JSON.parse(details);
      providerCode = kisProviderErrorCode(error?.msg_cd ?? error?.error_code);
    } catch {
      // Some upstream failures return a non-JSON body.
    }
    if (rejectedToken === undefined &&
        shouldRefreshKisToken(response.status, providerCode)) {
      return await kisGet(supabase, path, trId, query, allowNoDailyData, token);
    }
    throw new KisRequestError(
      `KIS request failed: ${response.status} ${details}`,
      response.status,
      providerCode,
    );
  }

  const json = await response.json() as Record<string, unknown>;
  if (!isKisSuccess(json)) {
    const providerCode = kisProviderErrorCode(json.msg_cd ?? json.error_code);
    if (rejectedToken === undefined &&
        shouldRefreshKisToken(response.status, providerCode)) {
      return await kisGet(supabase, path, trId, query, allowNoDailyData, token);
    }
    if (allowNoDailyData &&
        /(조회|해당).*(자료|데이터|내역).*(없|존재하지)/.test(String(json.msg1 ?? ""))) {
      return { output2: [] };
    }
    throw new KisRequestError(
      `KIS business failed: rt_cd=${String(json.rt_cd ?? "")} msg_cd=${
        providerCode
      } msg1=${String(json.msg1 ?? "")}`,
      response.status,
      providerCode,
    );
  }

  return json;
}

async function fetchDomesticPrice(
  supabase: SupabaseClient<any>,
  row: HoldingRow,
) {
  const json = await kisGet(
    supabase,
    KIS_STOCK_QUOTE_PATH,
    KIS_STOCK_QUOTE_TR_ID,
    {
      FID_COND_MRKT_DIV_CODE: "J",
      FID_INPUT_ISCD: row.symbol,
    },
  );
  return parseNumber(kisOutput(json).stck_prpr);
}

async function fetchOverseasPrice(
  supabase: SupabaseClient<any>,
  row: HoldingRow,
  allowMissing = false,
) {
  const json = await kisGet(
    supabase,
    KIS_OVERSEAS_STOCK_QUOTE_PATH,
    KIS_OVERSEAS_STOCK_QUOTE_TR_ID,
    {
      AUTH: "",
      EXCD: row.exchange_code,
      SYMB: row.symbol,
    },
    allowMissing,
  );
  return parseNumber(kisOutput(json).last);
}

async function fetchFundPrice(
  supabase: SupabaseClient<any>,
  row: HoldingRow,
) {
  const json = await kisGet(
    supabase,
    KIS_FUND_QUOTE_PATH,
    KIS_FUND_QUOTE_TR_ID,
    {
      FID_COND_MRKT_DIV_CODE: "J",
      FID_INPUT_ISCD: row.symbol,
    },
  );
  return parseNumber(kisOutput(json).stck_prpr);
}

async function fetchCoinPrice(row: HoldingRow) {
  const ticker = await fetchCoinoneTicker(
    COINONE_TICKER_URL_TEMPLATE,
    row.currency_code,
    row.symbol,
  );
  return parseNumber(ticker?.last);
}

async function fetchCurrentPrice(
  supabase: SupabaseClient<any>,
  row: HoldingRow,
) {
  if (!row.symbol.trim() || isCashLikeHolding(row)) {
    return null;
  }

  if (row.asset_type === "코인") {
    return await fetchCoinPrice(row);
  }

  if (row.asset_type === "펀드") {
    return await fetchFundPrice(supabase, row);
  }

  if (isUsdHolding(row)) {
    if (!row.exchange_code.trim()) return null;
    return await fetchOverseasPrice(supabase, row);
  }

  return await fetchDomesticPrice(supabase, row);
}

async function fetchOfficialClose(
  supabase: SupabaseClient<any>,
  row: HoldingRow,
  date: string,
) {
  const exchange = isUsdHolding(row) ? row.exchange_code : "";
  const rows = await readDailyCloseRows(
    (path, trId, query, allowNoDailyData) =>
      kisGet(supabase, path, trId, query, allowNoDailyData),
    row.symbol,
    exchange,
    date,
    date,
  );
  const period = rows.find((entry) =>
    String(exchange ? entry.xymd : entry.stck_bsop_date) === date
  );
  return parseNumber(exchange ? period?.clos : period?.stck_clpr);
}

async function fetchHoldingQuote(
  supabase: SupabaseClient<any>,
  row: HoldingRow,
  plan: StockQuotePlan | null,
) {
  const fetchPrice = (holding: HoldingRow) => plan?.kind === "close"
    ? fetchOfficialClose(supabase, holding, plan.date)
    : fetchCurrentPrice(supabase, holding);
  // Older rows store a country code rather than a KIS exchange code.
  if (!plan || row.exchange_code !== "US") return await fetchPrice(row);

  for (const exchange_code of ["NAS", "NYS", "AMS"]) {
    // Use the existing market-specific API, without changing the stored instrument.
    const instrument = { ...row, exchange_code };
    const price = plan.kind === "close"
      ? await fetchOfficialClose(supabase, instrument, plan.date)
      : await fetchOverseasPrice(supabase, instrument, true);
    if (price != null && price > 0) return price;
  }
  return null;
}

function normalizeHoldingRow(row: Record<string, unknown>): HoldingRow {
  const asset = (row.assets ?? {}) as Record<string, unknown>;
  return {
    id: row.id as string | number,
    client_id: typeof row.client_id === "string" ? row.client_id : null,
    user_id: String(row.user_id ?? ""),
    asset_type: String(row.instrument_asset_type ?? asset.asset_type ?? ""),
    symbol: String(row.symbol ?? "").trim().toUpperCase(),
    currency_code: String(row.currency_code ?? "").trim().toUpperCase(),
    exchange_code: String(row.exchange_code ?? "").trim().toUpperCase(),
    deleted_at: row.deleted_at == null ? null : String(row.deleted_at),
    current_price: parseNumber(row.current_price),
    market_updated_at: typeof row.market_updated_at === "string"
      ? row.market_updated_at
      : null,
  };
}

Deno.serve(async (req) => {
  let releaseRefresh: (() => Promise<void>) | undefined;
  try {
    requireEnv("SUPABASE_URL", SUPABASE_URL);
    requireEnv("SUPABASE_SERVICE_ROLE_KEY", SUPABASE_SERVICE_ROLE_KEY);

    const supabase = createClient<any>(
      SUPABASE_URL,
      SUPABASE_SERVICE_ROLE_KEY,
      {
        auth: { persistSession: false, autoRefreshToken: false },
      },
    );

    const body = req.method === "POST"
      ? await req.json().catch(() => ({}))
      : {};
    const requestedUserId = typeof body?.user_id === "string" && body.user_id
      ? body.user_id
      : null;
    const readOnly = body?.mode === "read";

    const cronSecret = Deno.env.get("CRON_SECRET");
    let targetUserId = requestedUserId;
    if (readOnly || !cronSecret || req.headers.get("x-cron-secret") !== cronSecret) {
      const auth = await authenticateUser(
        req.headers.get("Authorization"),
        SUPABASE_URL,
        Deno.env.get("SUPABASE_ANON_KEY") ?? "",
      );
      if (!auth.userId) {
        return Response.json({ ok: false, error: "Unauthorized" }, {
          status: 401,
        });
      }
      if (requestedUserId && requestedUserId !== auth.userId) {
        return Response.json({ ok: false, error: "Forbidden" }, {
          status: 403,
        });
      }
      targetUserId = auth.userId;
    }

    if (isMarketDetailMode(body?.mode)) {
      try {
        return await readMarketDetail(
          body.mode,
          body,
          (path, trId, query, allowNoDailyData) =>
            kisGet(supabase, path, trId, query, allowNoDailyData),
          {
            domestic: { path: KIS_STOCK_QUOTE_PATH, trId: KIS_STOCK_QUOTE_TR_ID },
            overseas: {
              path: KIS_OVERSEAS_STOCK_QUOTE_PATH,
              trId: KIS_OVERSEAS_STOCK_QUOTE_TR_ID,
            },
            fund: { path: KIS_FUND_QUOTE_PATH, trId: KIS_FUND_QUOTE_TR_ID },
            componentScreenCode: Deno.env.get("KIS_FUND_COMPONENTS_SCR_DIV_CODE") ??
              "11216",
          },
        );
      } catch (error) {
        if (error instanceof KisRequestError) {
          console.warn("KIS market detail request failed", {
            mode: body.mode,
            status: error.status,
            providerCode: error.providerCode,
          });
        } else {
          console.warn("KIS market detail could not be loaded", {
            mode: body.mode,
            errorType: error instanceof Error ? error.name : typeof error,
          });
        }
        return Response.json({ ok: false, error: "market_data_unavailable" }, {
          status: 502,
        });
      }
    }

    if (isCoinMarketMode(body?.mode)) {
      try {
        return await readCoinMarket(body.mode, body, COINONE_TICKER_URL_TEMPLATE);
      } catch {
        return Response.json({ ok: false, error: "market_data_unavailable" }, {
          status: 502,
        });
      }
    }

    if (!readOnly) {
      const { data: token, error } = await supabase.rpc(
        "acquire_holding_quote_refresh",
      );
      if (error) throw new Error("Could not acquire the holding quote refresh");
      if (!token) {
        return Response.json({
          ok: true,
          skipped_reason: "refresh_in_progress",
          processed_count: 0,
          updated_count: 0,
          refreshed_count: 0,
          skipped_count: 0,
          recomputed_assets_count: 0,
          failures: [],
        }, { headers: jsonHeaders });
      }

      releaseRefresh = async () => {
        const { error } = await supabase.rpc("release_holding_quote_refresh", {
          p_token: token,
        });
        if (error) throw error;
      };
    }

    let priceRevision: string | undefined;
    if (
      readOnly && targetUserId && body.client_id == null &&
      typeof body.price_revision === "string"
    ) {
      const { data, error } = await supabase.rpc("holding_price_read_revision", {
        p_user_id: targetUserId,
      });
      if (error || typeof data !== "string") {
        throw new Error("Could not check the price revision");
      }
      priceRevision = data;
      if (priceRevision === body.price_revision) {
        return Response.json({
          ok: true,
          price_revision: priceRevision,
          unchanged: true,
        });
      }
    }

    const now = new Date();
    const plans = { KR: stockQuotePlan("KR", now), US: stockQuotePlan("US", now) };
    const useQuoteChecks = readOnly || plans.KR?.kind === "close" ||
      plans.US?.kind === "close";
    const eligibleMarkets = [
      "continuous",
      ...(["KR", "US"] as const).filter((market) => plans[market]),
    ];
    const { data } = await fetchAllRows(() => {
      let query = supabase
        .from("holding_quote_candidates")
        .select(
          `id, asset_id, client_id, user_id, symbol, currency_code, exchange_code, current_price, instrument_asset_type:asset_type, ${useQuoteChecks ? "market_updated_at:quote_checked_at" : "market_updated_at"}`,
          { count: "exact" },
        );

      if (targetUserId) {
        query = query.eq("user_id", targetUserId);
      }
      if (readOnly) {
        query = query.not("client_id", "is", null)
          .not("quote_checked_at", "is", null).gt("current_price", 0);
        if (body.client_id != null) query = query.eq("client_id", body.client_id);
      } else {
        query = query.in("quote_market", eligibleMarkets);
      }
      return query.order("id");
    });

    const candidates = (data ?? [])
      .map((source) => ({
        source,
        holding: normalizeHoldingRow(source as Record<string, unknown>),
      }))
      .filter(({ holding }) => ["주식", "펀드", "코인"].includes(holding.asset_type));

    if (readOnly) {
      return Response.json({
        ok: true,
        price_revision: priceRevision,
        prices: candidates.map(({ holding }) => holding).filter((holding) =>
          holding.client_id && holding.market_updated_at &&
          holding.current_price != null && holding.current_price > 0
        ).map((holding) => ({
          client_id: holding.client_id,
          symbol: holding.symbol,
          currency_code: holding.currency_code,
          exchange_code: holding.exchange_code,
          current_price: holding.current_price,
          market_updated_at: holding.market_updated_at,
        })),
      });
    }

    let updatedCount = 0;
    let refreshedCount = 0;
    let skippedCount = 0;
    let recomputedAssetsCount = 0;
    const failures: Array<{ holding_id: string | number; error: string }> = [];

    const batches = new Map<string, Array<Record<string, unknown>>>();
    const quotes = new Map<
      string,
      Promise<{ price: number | null; fetchedAt: string }>
    >();
    for (const { holding, source } of candidates) {
      try {
        const coin = holding.asset_type === "코인";
        const market = stockMarket(holding.currency_code, holding.exchange_code);
        const plan = !coin && market ? plans[market] : null;
        if (!holding.symbol || isCashLikeHolding(holding) || (!coin && market && !plan) ||
            (plan?.kind === "close" && holding.market_updated_at &&
              Date.parse(holding.market_updated_at) >= Date.parse(plan.checkedAt))) {
          skippedCount += 1;
          continue;
        }
        const key = JSON.stringify([
          holding.asset_type,
          holding.currency_code,
          holding.exchange_code,
          holding.symbol,
        ]);
        let quote = quotes.get(key);
        if (!quote) {
          // Order overlapping runs by request start, even if an older response arrives last.
          const fetchedAt = plan?.checkedAt ?? nowIso();
          const request = fetchHoldingQuote(supabase, holding, plan);
          quote = request.then((price) => ({ price, fetchedAt }));
          quotes.set(key, quote);
        }
        const { price, fetchedAt } = await quote;
        if (price == null || price <= 0) {
          skippedCount += 1;
          continue;
        }

        const batch = batches.get(holding.user_id) ?? [];
        batch.push({
          id: holding.id, asset_id: source.asset_id, symbol: source.symbol,
          currency_code: source.currency_code, exchange_code: source.exchange_code,
          price, checked_at: fetchedAt,
        });
        batches.set(holding.user_id, batch);
      } catch (error) {
        failures.push({
          holding_id: holding.id,
          error: error instanceof Error ? error.message : String(error),
        });
      }
    }

    for (const [userId, quotesForUser] of batches) {
      const { data: result, error } = await supabase.rpc("apply_holding_quote_batch", {
        p_user_id: userId,
        p_quotes: quotesForUser,
      });
      if (error) {
        failures.push({ holding_id: "apply_holding_quote_batch", error: error.message });
        continue;
      }
      refreshedCount += result.refreshed;
      updatedCount += result.updated;
      recomputedAssetsCount += result.recomputed;
      skippedCount += quotesForUser.length - result.refreshed;
    }

    const status = failures.length > 0 && refreshedCount === 0 ? 500 : 200;

    return new Response(
      JSON.stringify({
        ok: failures.length === 0,
        processed_count: candidates.length,
        updated_count: updatedCount,
        refreshed_count: refreshedCount,
        skipped_count: skippedCount,
        recomputed_assets_count: recomputedAssetsCount,
        failures,
      }),
      {
        status,
        headers: jsonHeaders,
      },
    );
  } catch (error) {
    return new Response(
      JSON.stringify({
        ok: false,
        error: error instanceof Error ? error.message : String(error),
      }),
      {
        status: 500,
        headers: jsonHeaders,
      },
    );
  } finally {
    if (releaseRefresh) {
      try {
        await releaseRefresh();
      } catch {
        console.warn("Could not release the holding quote refresh lease");
      }
    }
  }
});
