import { matchesDiagnosisInput } from "./diagnosis_cache.ts";

const current = {
  cash_weight: 10,
  top_holdings: [{ symbol: "A", weight: 90, market: undefined }],
};
Deno.test("diagnosis history tolerates reordered JSON keys and missing optional fields", () => {
  if (
    !matchesDiagnosisInput({
      top_holdings: [{ weight: 90, symbol: "A" }],
      cash_weight: 10,
    }, current)
  ) {
    throw new Error("same portfolio missed");
  }
});
Deno.test("diagnosis history rejects changes even if total value is unchanged", () => {
  for (
    const candidate of [null, {}, { ...current, cash_weight: 15 }, {
      cash_weight: 10,
      top_holdings: [{ symbol: "B", weight: 90 }],
    }]
  ) {
    if (matchesDiagnosisInput(candidate, current)) {
      throw new Error("stale portfolio matched");
    }
  }
});
