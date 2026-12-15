type Prices = Record<string, string | number>;
export type CloseCache = {
  read: (
    instrument: string,
    from: string,
    through: string,
  ) => Promise<{ complete: boolean; prices: Prices } | null>;
  store: (
    instrument: string,
    from: string,
    through: string,
    prices: Prices,
  ) => void;
};

export async function cachedCloses(
  cache: CloseCache,
  instrument: string,
  overseas: boolean,
  from: string,
  through: string,
) {
  try {
    const hit = await cache.read(instrument, from, through);
    if (!hit) return null;
    const dates = Object.keys(hit.prices).sort().reverse();
    // Older apps treat a short domestic page as the end of history.
    if (!dates.length || (!overseas && !hit.complete && dates.length < 100)) {
      return null;
    }
    return dates.map((date) =>
      overseas
        ? { xymd: date, clos: hit.prices[date] }
        : { stck_bsop_date: date, stck_clpr: hit.prices[date] }
    );
  } catch {
    console.warn("Close cache read failed");
    return null;
  }
}

export function storeCloses(
  cache: CloseCache,
  instrument: string,
  overseas: boolean,
  from: string,
  through: string,
  rows: Record<string, string | number>[],
) {
  const prices: Prices = {};
  for (const row of rows) {
    const day = String(row[overseas ? "xymd" : "stck_bsop_date"] ?? "");
    const price = row[overseas ? "clos" : "stck_clpr"];
    if (!day && !price) continue;
    const value = Number(String(price).replaceAll(",", ""));
    if (
      !/^\d{8}$/.test(day) || day > through || !Number.isFinite(value) ||
      value <= 0
    ) return;
    prices[day] = price;
  }
  const first = Object.keys(prices).sort()[0];
  if (!first) return;
  // Only a short, range-bounded domestic response proves coverage back to from.
  const start = !overseas && rows.length < 100 ? from : first;
  cache.store(instrument, start, through, prices);
}
