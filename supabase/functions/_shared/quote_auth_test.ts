import assert from "node:assert/strict";
import { createQuoteAuth } from "./quote_auth.ts";
const url = "https://example.test";

Deno.test("missing and rejected credentials fail closed", async () => {
  let calls = 0;
  const verify = createQuoteAuth(url, "test", () => {
    calls++;
    return Promise.resolve(
      Response.json({ message: "denied" }, { status: 401 }),
    );
  });
  for (
    const [header, stock] of [[null, false], ["Bearer malformed", true], [
      "Bearer expired",
      false,
    ]] as const
  ) {
    const r = await verify(header, stock);
    assert.ok(r instanceof Response);
    assert.equal(r.status, 401);
  }
  assert.equal(calls, 1);
});

Deno.test("an upstream failure is not an invalid login and exposes no error details", async () => {
  for (const status of [429, 500, 502, 503, 504]) {
    const verify = createQuoteAuth(
      url,
      "test",
      () => Promise.resolve(Response.json({ message: "private" }, { status })),
    );
    const r = await verify("Bearer example", false);
    assert.ok(r instanceof Response);
    assert.equal(r.status, 503);
    assert.deepEqual(await r.json(), { ok: false, error: "auth_unavailable" });
  }
});

Deno.test("timeout aborts auth fetch and a later request can succeed", async () => {
  let aborted = false;
  const verify = createQuoteAuth(url, "test", (_, options) => {
    if (aborted) return Promise.resolve(Response.json({ id: "second" }));
    const signal = (options as RequestInit).signal!;
    return new Promise((_, reject) =>
      signal.addEventListener("abort", () => {
        aborted = true;
        reject(signal.reason);
      }, { once: true })
    );
  }, 50);
  const r = await verify("Bearer first", false);
  assert.ok(r instanceof Response);
  assert.equal(r.status, 503);
  assert.ok(aborted);
  assert.deepEqual(await verify("Bearer second", false), { userId: "second" });
});

Deno.test("concurrent auth requests do not share identities", async () => {
  const verify = createQuoteAuth(url, "test", (_, options) => {
    const header = new Headers((options as RequestInit).headers).get(
      "authorization",
    );
    return Promise.resolve(
      Response.json({ id: header === "Bearer first" ? "A" : "B" }),
    );
  });
  assert.deepEqual(
    await Promise.all([
      verify("Bearer first", false),
      verify("Bearer second", false),
    ]),
    [{ userId: "A" }, { userId: "B" }],
  );
});
