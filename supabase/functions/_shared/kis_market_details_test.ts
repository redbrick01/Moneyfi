import assert from "node:assert/strict";
import { readMarketDetail } from "./kis_market_details.ts";

const endpoints = {
  domestic: {
    path: "/uapi/domestic-stock/v1/quotations/inquire-price",
    trId: "FHKST01010100",
  },
  overseas: {
    path: "/uapi/overseas-price/v1/quotations/price-detail",
    trId: "HHDFS76200200",
  },
  fund: {
    path: "/uapi/etfetn/v1/quotations/inquire-price",
    trId: "FHPST02400000",
  },
  componentScreenCode: "11216",
};

Deno.test("daily closes use the specified exchange and return only date and close", async () => {
  const response = await readMarketDetail(
    "daily_closes",
    { symbol: "aapl", exchange: "nas", from: "20260101", through: "20260110" },
    (path, trId, query, allowNoDailyData) => {
      assert.equal(path, "/uapi/overseas-price/v1/quotations/dailyprice");
      assert.equal(trId, "HHDFS76240000");
      assert.equal(allowNoDailyData, true);
      assert.equal(query.EXCD, "NAS");
      assert.equal(query.SYMB, "AAPL");
      assert.equal(query.BYMD, "20260110");
      return Promise.resolve({
        output2: [{ xymd: "20260109", clos: "250.50", other: "omitted" }],
      });
    },
    endpoints,
  );
  assert.deepEqual(await response.json(), {
    ok: true,
    output2: [{ xymd: "20260109", clos: "250.50" }],
  });
});

Deno.test("invalid dates are rejected before fetching KIS", async () => {
  const response = await readMarketDetail(
    "daily_closes",
    { symbol: "005930", from: "20260230", through: "20260303" },
    () => {
      throw new Error("Unexpected KIS request");
    },
    endpoints,
  );
  assert.equal(response.status, 400);
  assert.equal((await response.json()).error, "invalid_date_range");
});

Deno.test("domestic daily closes accept the ten-year chart period", async () => {
  const response = await readMarketDetail(
    "daily_closes",
    { symbol: "005930", from: "20160110", through: "20260110" },
    (_path, trId, query) => {
      assert.equal(trId, "FHKST03010100");
      assert.equal(query.FID_INPUT_DATE_1, "20160110");
      return Promise.resolve({ output2: [] });
    },
    endpoints,
  );
  assert.equal(response.status, 200);
});

Deno.test("fund NAV and component queries only return their allowed fields", async () => {
  const nav = await readMarketDetail(
    "fund_nav",
    { symbol: "069500" },
    (path, trId, query) => {
      assert.equal(query.FID_INPUT_ISCD, "069500");
      if (path === endpoints.fund.path) {
        assert.equal(trId, endpoints.fund.trId);
        return Promise.resolve({
          output: { nav: "100", stck_prpr: "105", stck_dryy_hgpr: "500" },
        });
      }
      assert.equal(path, endpoints.domestic.path);
      assert.equal(trId, endpoints.domestic.trId);
      return Promise.resolve({ output: { w52_hgpr: "200", w52_lwpr: "50" } });
    },
    endpoints,
  );
  assert.deepEqual(await nav.json(), {
    ok: true,
    output: { nav: "100", stck_prpr: "105", w52_hgpr: "200", w52_lwpr: "50" },
  });

  const details = await readMarketDetail(
    "fund_details",
    { symbol: "069500" },
    (_path, trId, query) => {
      assert.equal(trId, "FHKST121600C0");
      assert.equal(query.FID_COND_SCR_DIV_CODE, "11216");
      return Promise.resolve({
        output1: { oprc_nav: "99", secret_like_field: "ignored" },
        output2: Array.from(
          { length: 15 },
          () => ({ stck_shrn_iscd: "005930" }),
        ),
      });
    },
    endpoints,
  );
  const data = await details.json();
  assert.deepEqual(data.output1, { oprc_nav: "99" });
  assert.equal(data.output2.length, 10);
});

Deno.test("stock details expose market, valuation, and 52-week fields for both exchanges", async () => {
  const domestic = await readMarketDetail(
    "stock_details",
    { symbol: "005930" },
    (path, trId, query) => {
      assert.equal(path, endpoints.domestic.path);
      assert.equal(trId, endpoints.domestic.trId);
      assert.equal(query.FID_INPUT_ISCD, "005930");
      return Promise.resolve({
        output: {
          stck_oprc: "152000",
          w52_hgpr: "200000",
          per: "25",
          other: "discarded",
        },
      });
    },
    endpoints,
  );
  assert.deepEqual(await domestic.json(), {
    ok: true,
    output: { stck_oprc: "152000", w52_hgpr: "200000", per: "25" },
  });

  const overseas = await readMarketDetail(
    "stock_details",
    { symbol: "tqqq", exchange: "nas" },
    (path, trId, query) => {
      assert.equal(path, "/uapi/overseas-price/v1/quotations/price-detail");
      assert.equal(trId, "HHDFS76200200");
      assert.deepEqual(query, { AUTH: "", EXCD: "NAS", SYMB: "TQQQ" });
      return Promise.resolve({
        output: {
          last: "45.2800",
          base: "46.1900",
          open: "41.6050",
          high: "45.4799",
          low: "39.5900",
          tvol: "192851292",
          h52p: "87.7178",
          l52p: "37.1623",
          perx: "0.00",
          other: "discarded",
        },
      });
    },
    endpoints,
  );
  assert.deepEqual(await overseas.json(), {
    ok: true,
    output: {
      last: "45.2800",
      base: "46.1900",
      open: "41.6050",
      high: "45.4799",
      low: "39.5900",
      tvol: "192851292",
      h52p: "87.7178",
      l52p: "37.1623",
      perx: "0.00",
    },
  });
});

Deno.test("missing overseas session fields fall back to the latest dated daily quote", async () => {
  const response = await readMarketDetail(
    "stock_details",
    { symbol: "AAPL", exchange: "NAS" },
    (path, trId, query, allowNoDailyData) => {
      if (path === endpoints.overseas.path) {
        return Promise.resolve({
          output: { last: "195.50", base: "190", open: "0.00", tvol: 0, pvol: "500" },
        });
      }
      assert.equal(path, "/uapi/overseas-price/v1/quotations/dailyprice");
      assert.equal(trId, "HHDFS76240000");
      assert.equal(allowNoDailyData, true);
      assert.deepEqual(query, {
        AUTH: "", EXCD: "NAS", SYMB: "AAPL", GUBN: "0", BYMD: "", MODP: "0",
      });
      return Promise.resolve({
        output2: [
          { xymd: "20261208", open: 0, tvol: 0 },
          { xymd: "20261204", open: "192" },
          { xymd: "20261207", open: "193", tvol: "1200", other: "omitted" },
        ],
      });
    },
    endpoints,
  );
  assert.deepEqual(await response.json(), {
    ok: true,
    output: { last: "195.50", base: "190", open: "0.00", tvol: 0, pvol: "500" },
    dailySession: { xymd: "20261207", open: "193", tvol: "1200" },
  });
});

Deno.test("a failed daily session read preserves the overseas quote", async () => {
  const response = await readMarketDetail(
    "stock_details",
    { symbol: "AAPL", exchange: "NAS" },
    (path) => path === endpoints.overseas.path
      ? Promise.resolve({ output: { last: "195.50", base: "190", open: 0 } })
      : Promise.reject(new Error("daily prices unavailable")),
    endpoints,
  );
  assert.deepEqual(await response.json(), {
    ok: true,
    output: { last: "195.50", base: "190", open: 0 },
  });
});

Deno.test("legacy US resolves the same verified exchange for quotes and history", async () => {
  const calls: string[] = [];
  const read = (path: string, _id: string, query: Record<string,string>) => {
    calls.push(query.EXCD);
    if (path === endpoints.overseas.path) {
      return Promise.resolve({output: {rsym: query.EXCD === "NYS" ? "DNYSABC" : "DNASOTHER", last: "10", open: "9"}});
    }
    assert.equal(query.EXCD, "NYS");
    return Promise.resolve({output2: [{xymd:"20260109",clos:"10"}]});
  };
  const quote = await readMarketDetail("stock_details", {symbol:"ABC", exchange:"US"}, read, endpoints);
  assert.equal((await quote.json()).resolved_exchange, "NYS");
  assert.deepEqual(calls.splice(0), ["NAS","NYS"]);
  const chart = await readMarketDetail("daily_closes", {symbol:"ABC", exchange:"US", exchange_hint:"NYS", from:"20260101", through:"20260109"}, read, endpoints);
  assert.equal((await chart.json()).output2[0].clos,"10");
  assert.deepEqual(calls, ["NYS","NYS"]);
});

Deno.test("visible domestic rows share one KIS call and match by symbol", async () => {
  let calls = 0;
  const read = async (_: string, id: string, query: Record<string, string>) => {
    calls++;
    assert.equal(id, "FHKST11300006");
    assert.equal(query.FID_INPUT_ISCD_2, "000660");
    return { output: [
      { inter_shrn_iscd: "000660", inter2_prpr: "200", inter2_prdy_vrss: "5",
        prdy_vrss_sign: "5", prdy_ctrt: "-2.44", other: "omit" },
      { inter_shrn_iscd: "005930", inter2_prpr: "0" },
      { inter_shrn_iscd: "111111", inter2_prpr: "100" },
    ] };
  };
  const response = await readMarketDetail("stock_details",
    { symbols: ["005930", "000660"] }, read, endpoints);
  assert.deepEqual(await response.json(), { ok: true, quotes: {
    "000660": { stck_prpr: "200", prdy_vrss: "5", prdy_vrss_sign: "5", prdy_ctrt: "-2.44" },
  } });
  for (const symbols of [[], ["005930", "bad"], ["005930", "005930"],
    Array.from({ length: 31 }, (_, i) => String(100000 + i))]) {
    assert.equal((await readMarketDetail("stock_details", { symbols }, read, endpoints)).status, 400);
  }
  assert.equal(calls, 1);
});

Deno.test("US list rows skip optional daily session reads", async () => {
  let calls = 0;
  const response = await readMarketDetail("stock_details",
    { symbol: "ABC", exchange: "US", summary: true },
    async () => {
      calls++;
      return { output: { rsym: "DNASABC", last: "123", base: "120" } };
    }, endpoints);
  assert.equal(calls, 1);
  assert.equal((await response.json()).output.last, "123");
});

Deno.test("cached overseas history skips exchange discovery and KIS", async () => {
  const response = await readMarketDetail(
    "daily_closes",
    { symbol: "abc", exchange: "US", from: "20260101", through: "20260106" },
    () => { throw new Error("Unexpected upstream call"); },
    endpoints,
    {
      read: async (key) => {
        assert.equal(key, "US:ABC");
        return { complete: true, prices: { "20260102": "10", "20260105": "12" } };
      },
      store: () => assert.fail("Unexpected write"),
    },
  );
  assert.deepEqual(await response.json(), { ok: true, output2: [
    { xymd: "20260105", clos: "12" }, { xymd: "20260102", clos: "10" },
  ] });
});

Deno.test("short incomplete domestic cache or DB failure falls through to KIS", async () => {
  for (const fail of [true, false]) {
    let calls = 0;
    let saved: unknown;
    const response = await readMarketDetail(
      "daily_closes",
      { symbol: "005930", from: "20260101", through: "20260106" },
      async () => {
        calls++;
        return { output2: [{ stck_bsop_date: "20260105", stck_clpr: "10", extra: 1 }] };
      },
      endpoints,
      {
        read: async () => {
          if (fail) throw new Error("unavailable");
          return { complete: false, prices: { "20260105": "10" } };
        },
        store: (...args) => { saved = args; },
      },
    );
    assert.equal(response.status, 200);
    assert.equal(calls, 1);
    assert.deepEqual(saved, ["KR:005930", "20260101", "20260106", { "20260105": "10" }]);
  }
});

Deno.test("full domestic page only covers the dates actually returned", async () => {
  const rows = Array.from({ length: 100 }, (_, i) => ({
    stck_bsop_date: new Date(Date.UTC(2025, 0, i + 1)).toISOString().slice(0, 10).replaceAll("-", ""),
    stck_clpr: "100",
  }));
  let first = "";
  await readMarketDetail("daily_closes",
    { symbol: "005930", from: "20200101", through: "20250410" },
    async () => ({ output2: rows }), endpoints,
    { read: async () => null, store: (_key, day) => { first = day; } });
  assert.equal(first, "20250101");
});

Deno.test("chart adjustments are opt-in and never share raw cache entries", async () => {
  for (const overseas of [false, true]) {
    const instrument = overseas ? "NAS:AAPL" : "KR:005930";
    for (const adjusted of [true, false]) {
      const keys: string[] = [];
      const response = await readMarketDetail("daily_closes", {
        symbol: overseas ? "AAPL" : "005930",
        exchange: overseas ? "NAS" : "",
        from: "20260102", through: "20260105",
        ...(adjusted ? { adjusted: "1" } : {}),
      }, async (_path, _id, query) => {
        if (overseas) assert.equal(query.MODP, adjusted ? "1" : "0");
        else assert.equal(query.FID_ORG_ADJ_PRC, adjusted ? "0" : "1");
        return { output2: [overseas
          ? { xymd: "20260102", clos: "100" }
          : { stck_bsop_date: "20260102", stck_clpr: "100" }] };
      }, endpoints, {
        read: async (key) => { keys.push(key); return null; },
        store: (key) => { keys.push(key); },
      });
      assert.equal(response.status, 200);
      assert.equal(keys.length, 2);
      assert.equal(keys[0], keys[1]);
      if (adjusted) {
        assert.ok(keys[0].startsWith("adj:") && keys[0].endsWith(":" + instrument));
      } else assert.equal(keys[0], instrument);
    }
  }
});
