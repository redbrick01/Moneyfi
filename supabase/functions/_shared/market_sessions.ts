import { krSessions, usSessions } from "./market_sessions_data.ts";

export type Market = "KR" | "US";
export type StockQuotePlan = {
  kind: "intraday" | "close";
  date: string;
  checkedAt: string;
};

const sessions = {
  KR: new Map(krSessions.map(([date, open, close]) => [date, { open, close }])),
  US: new Map(usSessions.map(([date, open, close]) => [date, { open, close }])),
};
const dateFormats = {
  KR: new Intl.DateTimeFormat("en", {
    timeZone: "Asia/Seoul", year: "numeric", month: "2-digit", day: "2-digit",
  }),
  US: new Intl.DateTimeFormat("en", {
    timeZone: "America/New_York", year: "numeric", month: "2-digit", day: "2-digit",
  }),
};

export function stockMarket(currency: string, exchange: string): Market | null {
  if (currency === "USD" && ["NAS", "NYS", "AMS", "US"].includes(exchange)) return "US";
  if (currency === "KRW" && ["", "KRX", "KOSPI", "KOSDAQ", "KONEX"].includes(exchange)) {
    return "KR";
  }
  return null;
}

export function stockQuotePlan(market: Market, now: Date): StockQuotePlan | null {
  const parts = Object.fromEntries(dateFormats[market].formatToParts(now)
    .map(({ type, value }) => [type, value]));
  const date = parts.year + parts.month + parts.day;
  const session = sessions[market].get(date);
  if (!session) return null;

  const millis = now.valueOf();
  const close = session.close * 1000;
  if (millis >= session.open * 1000 && millis < close) {
    return { kind: "intraday", date, checkedAt: now.toISOString() };
  }
  // Allow the daily feed to publish, then retry missing quotes for 90 minutes.
  // All retries use the same timestamp so the quote RPC accepts each close once.
  if (millis >= close + 5 * 60_000 && millis < close + 90 * 60_000) {
    return { kind: "close", date, checkedAt: new Date(close).toISOString() };
  }
  return null;
}
