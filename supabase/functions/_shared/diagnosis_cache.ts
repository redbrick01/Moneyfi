import { isDeepStrictEqual } from "node:util";

// Compare the stored jsonb with the JSON actually serialized to the database.
// Do not put a portfolio into PostgREST query parameters or request logs.
export function matchesDiagnosisInput(
  stored: unknown,
  current: object,
): boolean {
  return isDeepStrictEqual(stored, JSON.parse(JSON.stringify(current)));
}
