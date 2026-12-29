type Operation =
  | "revision"
  | "candidates"
  | "cursor_read"
  | "acquire"
  | "release"
  | "cursor_write"
  | "apply";

type Result = { status: number; error: { message: string } | null };

type Query<T> = {
  abortSignal(signal: AbortSignal): { retry(enabled: boolean): PromiseLike<T> };
};

const reads = new Set<Operation>(["revision", "candidates", "cursor_read"]);

export type QuoteDbSample = {
  op: Operation;
  attempt: number;
  ms: number;
  status: number;
};

// One extra attempt across the entire invocation, including paginated reads.
// A timed-out write may already have committed. Never replay it.
export function createQuoteDb(
  deadline: AbortSignal,
  samples?: QuoteDbSample[],
) {
  let retryAvailable = true;
  return async function run<T extends Result>(
    operation: Operation,
    build: () => Query<T>,
  ): Promise<T> {
    const read = reads.has(operation);
    const timeoutMs = read ? 8000 : 12000;
    for (let attempt = 1;; attempt++) {
      deadline.throwIfAborted();
      const start = performance.now();
      const timeout = AbortSignal.timeout(timeoutMs);
      // Rebuild the query on retry and disable the SDK's independent GET retries.
      const result = await build().abortSignal(
        AbortSignal.any([deadline, timeout]),
      ).retry(false);
      const elapsed = Math.round(performance.now() - start);
      samples?.push({
        op: operation,
        attempt,
        ms: elapsed,
        status: result.status,
      });
      if (!result.error) return result;

      // PostgREST wraps transport failures (including body timeouts) as status 0.
      const timedOut = timeout.aborted ||
        (result.status === 0 &&
          result.error.message.startsWith("TimeoutError:"));
      const transient = timedOut ||
        (result.status === 0 &&
          /^(TypeError|NetworkError|FetchError):/.test(result.error.message)) ||
        [502, 503, 504, 520].includes(result.status);
      const retry = read && retryAvailable && transient && !deadline.aborted;
      console.warn("quote_db_failure", {
        operation,
        attempt,
        status: result.status,
        timeout: timedOut,
        elapsed_ms: elapsed,
        retry,
      });
      if (!retry) return result;
      retryAvailable = false;
      await new Promise((resolve) =>
        setTimeout(resolve, 200 + Math.random() * 200)
      );
    }
  };
}

export function refreshOutcome(
  failures: number,
  refreshed: number,
  deferredChecks: number,
) {
  if (!failures) return { status: 200, outcome: "success" };
  if (refreshed || deferredChecks) {
    return { status: 207, outcome: "partial_failure" };
  }
  return { status: 500, outcome: "failed" };
}
