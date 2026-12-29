import { createClient } from "npm:@supabase/supabase-js@2.119.0";
import { parseBearerToken } from "./auth.ts";
import { type QuoteSession, shareKeyFetch } from "./quote_concurrency.ts";

const uuid = /^[0-9a-f]{8}-(?:[0-9a-f]{4}-){3}[0-9a-f]{12}$/i;
type Identity = { userId: string; session?: QuoteSession };

function unauthorized() {
  return Response.json({ ok: false, error: "Unauthorized" }, { status: 401 });
}

function unavailable(reason: string) {
  console.warn("quote_auth_unavailable", { reason });
  return Response.json({ ok: false, error: "auth_unavailable" }, {
    status: 503,
  });
}

function authFailure(error: { status?: number } | null, signal: AbortSignal) {
  signal.throwIfAborted();
  if (error?.status && [400, 401, 403, 422].includes(error.status)) {
    return unauthorized();
  }
  return unavailable("upstream");
}

// Only public signing keys can share an in-flight request. Each caller has its
// own timeout, credentials, and verification result.
export function createQuoteAuth(
  url: string,
  key: string,
  send: typeof fetch = fetch,
  timeoutMs = 10_000,
) {
  const request = shareKeyFetch(url, send);
  return async function verify(
    header: string | null,
    stockDetails: boolean,
  ): Promise<Identity | Response> {
    const token = parseBearerToken(header);
    if (!token) return unauthorized();
    if (!url || !key) return unavailable("configuration");
    const signal = AbortSignal.timeout(timeoutMs);
    const client = createClient(url, key, {
      auth: {
        persistSession: false,
        autoRefreshToken: false,
        detectSessionInUrl: false,
      },
      global: { fetch: (input, init) => request(input, { ...init, signal }) },
    });
    async function check(token: string): Promise<Identity | Response> {
      if (!stockDetails) {
        const { data, error } = await client.auth.getUser(token);
        if (error || typeof data.user?.id !== "string" || !data.user.id) {
          return authFailure(error, signal);
        }
        return { userId: data.user.id };
      }

      const { data, error } = await client.auth.getClaims(token);
      if (error) return authFailure(error, signal);
      const c = data?.claims;
      if (
        !c || c.iss !== url + "/auth/v1" ||
        c.role !== "authenticated" || !(c.aud === "authenticated" ||
          (Array.isArray(c.aud) && c.aud.includes("authenticated"))) ||
        typeof c.exp !== "number" || c.exp <= Date.now() / 1000 ||
        typeof c.sub !== "string" || !uuid.test(c.sub) ||
        typeof c.session_id !== "string" || !uuid.test(c.session_id)
      ) return unauthorized();
      return {
        userId: c.sub,
        session: { userId: c.sub, sessionId: c.session_id, expires: c.exp },
      };
    }

    // Bound the whole verification, including SDK work and response decoding.
    try {
      const expired = new Promise<never>((_, reject) => {
        signal.addEventListener("abort", () => reject(signal.reason), {
          once: true,
        });
      });
      return await Promise.race([check(token), expired]);
    } catch {
      return unavailable(signal.aborted ? "timeout" : "upstream");
    }
  };
}
