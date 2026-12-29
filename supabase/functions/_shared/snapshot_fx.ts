const maxAgeMs = 7 * 24 * 60 * 60 * 1000;

export function storedSnapshotRate(
  rate: number,
  recordedAt: string,
  now = Date.now(),
): number | null {
  const timestamp = Date.parse(recordedAt);
  return Number.isFinite(rate) && rate > 1 && Number.isFinite(timestamp) &&
      timestamp <= now && now - timestamp <= maxAgeMs
    ? rate
    : null;
}

// A snapshot is atomic per user. A partial total would look like a loss.
export function snapshotRateForUser(
  rate: number | null,
  holdings: readonly { currency_code: string; quantity: number }[],
  accounts: readonly { currency_code: string; balance: number }[],
): number | null {
  if (rate !== null && Number.isFinite(rate) && rate > 1) return rate;
  const hasUsd =
    holdings.some((h) =>
      h.currency_code.toUpperCase() === "USD" && h.quantity > 0
    ) || accounts.some((a) =>
      a.currency_code.toUpperCase() === "USD" && a.balance !== 0
    );
  // The non-null header uses identity only when no USD is converted.
  return hasUsd ? null : 1;
}
