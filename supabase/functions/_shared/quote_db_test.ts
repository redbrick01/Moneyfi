import assert from "node:assert/strict";
import { createClient } from "npm:@supabase/supabase-js@2.119.0";
import {
  createQuoteDb,
  type QuoteDbSample,
  refreshOutcome,
} from "./quote_db.ts";

function mockDb(send: () => Response) {
  let calls = 0;
  const client = createClient("https://example.test", "fake-key", {
    auth: { persistSession: false, autoRefreshToken: false },
    global: {
      fetch: (_url, init) => {
        calls++;
        assert.ok((init as RequestInit).signal);
        return Promise.resolve(send());
      },
    },
  });
  return { client, calls: () => calls };
}

Deno.test("timed out revision read retries once with a fresh builder", async () => {
  const db = mockDb(() => {
    if (db.calls() === 1) throw new DOMException("slow", "TimeoutError");
    return Response.json("rev2");
  });
  const samples: QuoteDbSample[] = [];
  const run = createQuoteDb(new AbortController().signal, samples);
  const result = await run(
    "revision",
    () => db.client.rpc("holding_price_read_revision"),
  );
  assert.deepEqual(samples.map(({ ms: _ms, ...rest }) => rest), [
    { op: "revision", attempt: 1, status: 0 },
    { op: "revision", attempt: 2, status: 200 },
  ]);
  assert.ok(samples.every((s) => s.ms >= 0 && Number.isInteger(s.ms)));
  assert.equal(result.data, "rev2");
  assert.equal(db.calls(), 2);
});

Deno.test("SDK retries cannot multiply the single retry shared across pages", async () => {
  const db = mockDb(() => Response.json({ message: "busy" }, { status: 503 }));
  const run = createQuoteDb(new AbortController().signal);
  for (let i = 0; i < 2; i++) {
    const result = await run(
      "candidates",
      () => db.client.from("holding_quote_candidates").select().range(i, i),
    );
    assert.equal(result.status, 503);
    assert.equal(db.calls(), i + 2);
  }
});

Deno.test("cursor read can retry a network error but cursor write never retries", async () => {
  const db = mockDb(() => {
    throw new TypeError("network failure");
  });
  for (const op of ["cursor_write", "cursor_read"] as const) {
    const run = createQuoteDb(new AbortController().signal);
    const result = await run(op, () => db.client.rpc("holding_quote_cursor"));
    assert.equal(result.status, 0);
    assert.equal(db.calls(), op === "cursor_write" ? 1 : 3);
  }
});

Deno.test("lease and batch writes never replay after an unknown commit", async () => {
  for (const op of ["acquire", "apply", "release"] as const) {
    const db = mockDb(() => {
      throw new DOMException("slow", "TimeoutError");
    });
    const result = await createQuoteDb(new AbortController().signal)(
      op,
      () => db.client.rpc(op),
    );
    assert.equal(result.status, 0);
    assert.equal(db.calls(), 1);
  }
});

Deno.test("do not retry authorization errors, rate limits or cancelled requests", async () => {
  for (const status of [400, 401, 403, 429]) {
    const db = mockDb(() => Response.json({ message: "rejected" }, { status }));
    const run = createQuoteDb(new AbortController().signal);
    await run(
      "candidates",
      () => db.client.from("holding_quote_candidates").select(),
    );
    assert.equal(db.calls(), 1);
  }
  const deadline = new AbortController();
  const db = mockDb(() => {
    deadline.abort();
    throw new DOMException("expired", "TimeoutError");
  });
  const run = createQuoteDb(deadline.signal);
  await run("revision", () => db.client.rpc("holding_price_read_revision"));
  await assert.rejects(
    run(
      "candidates",
      () => db.client.from("holding_quote_candidates").select(),
    ),
    { name: "AbortError" },
  );
  assert.equal(db.calls(), 1);
});

Deno.test("partial refresh is distinguishable even when only unchanged prices succeeded", () => {
  assert.deepEqual(refreshOutcome(0, 0, 0), {
    status: 200,
    outcome: "success",
  });
  assert.deepEqual(refreshOutcome(1, 4, 0), {
    status: 207,
    outcome: "partial_failure",
  });
  assert.equal(refreshOutcome(1, 0, 1).status, 207);
  assert.deepEqual(refreshOutcome(1, 0, 0), { status: 500, outcome: "failed" });
});
