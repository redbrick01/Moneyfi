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

function marketDate(market: Market, now: Date) {
  const parts = Object.fromEntries(dateFormats[market].formatToParts(now)
    .map(({ type, value }) => [type, value]));
  return parts.year + parts.month + parts.day;
}

// A split can rebase every historical page. Keep one adjustment basis across
// pagination, and retire pre-open and intraday prices at session boundaries.
export function adjustmentEpoch(market: Market, now: Date) {
  const date = marketDate(market, now);
  const session = sessions[market].get(date);
  if (!session) return date;
  const seconds = now.valueOf() / 1000;
  return date + (seconds < session.open ? "pre" : seconds < session.close ? "open" : "close");
}

export function stockQuotePlan(market: Market, now: Date): StockQuotePlan | null {
  const date = marketDate(market, now);
  const session = sessions[market].get(date);
  if (!session) return null;

  const millis = now.valueOf();
  const close = session.close * 1000;
  if (millis >= session.open * 1000 && millis < close) {
    return { kind: "intraday", date, checkedAt: now.toISOString() };
  }
  // Once the daily feed is available, catch up missing closes even after an outage.
  // After 90 minutes, use one five-minute cron slot per quarter hour until midnight.
  const minutesSinceClose = Math.floor((millis - close) / 60_000);
  if (minutesSinceClose >= 5 &&
      (minutesSinceClose < 90 || minutesSinceClose % 15 < 5)) {
    return { kind: "close", date, checkedAt: new Date(close).toISOString() };
  }
  return null;
}
