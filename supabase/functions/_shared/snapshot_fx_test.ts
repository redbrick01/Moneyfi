import assert from "node:assert/strict";
import { snapshotRateForUser, storedSnapshotRate } from "./snapshot_fx.ts";

Deno.test("latest USD/KRW rejects sentinel, invalid, and expired records", () => {
  const date = "2026-12-10T00:00:00Z";
  const week = Date.parse("2026-12-17T00:00:00Z");
  assert.equal(storedSnapshotRate(1400, date, week), 1400);
  assert.equal(storedSnapshotRate(1400, date, week + 1), null);
  assert.equal(storedSnapshotRate(1400, "bad", week), null);
  assert.equal(storedSnapshotRate(1400, date, Date.parse(date) - 1), null);
  for (const rate of [0, 1, -1, NaN, Infinity]) {
    assert.equal(storedSnapshotRate(rate, date, week), null);
  }
});

Deno.test("missing FX blocks only users with nonzero USD exposure", () => {
  const usd = { currency_code: "USD", quantity: 10 };
  const krw = { currency_code: "KRW", balance: 5000 };
  const cash = { currency_code: "USD", balance: -1 };
  assert.equal(snapshotRateForUser(null, [usd], [krw]), null);
  assert.equal(snapshotRateForUser(1, [], [cash]), null);
  assert.equal(snapshotRateForUser(1400, [usd], [cash]), 1400);
  assert.equal(snapshotRateForUser(null, [{ ...usd, quantity: 0 }], [krw]), 1);
  assert.equal(snapshotRateForUser(null, [], [{ ...cash, balance: 0 }]), 1);
});
