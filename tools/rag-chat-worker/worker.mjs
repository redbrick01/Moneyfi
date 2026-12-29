const table = 'rag_chat_requests';

// Notifications are hints. Only the atomic RPC assigns work, including
// abandoned claims. Never replay a write after an ambiguous transport error.
function execute(query) {
  return query.abortSignal(AbortSignal.timeout(15_000)).retry(false).throwOnError();
}

export async function processOne(db, answerRagChat) {
  const { data } = await execute(db.rpc('claim_rag_chat_request'));
  if (!Array.isArray(data)) throw new Error('Unexpected claim response');
  const [row] = data;
  if (!row) return false;

  const messages = (row.local_history ?? []).slice(-3).flatMap((turn) => [
    { role: 'user', content: turn?.question },
    { role: 'assistant', content: turn?.answer },
  ]);
  messages.push({ role: 'user', content: row.question });
  let result;
  let timer;
  try {
    // Leave time to finish delivery before the four-minute lease expires.
    const deadline = new Promise((_, reject) => {
      timer = setTimeout(() => reject(new Error('Answer timeout')), 195_000);
    });
    const { answer, sources } = await Promise.race([
      answerRagChat({ question: row.question, messages }), deadline,
    ]);
    if (typeof answer !== 'string' || !answer.trim()) throw new Error('Empty answer');
    result = { status: 'done', answer, sources: Array.isArray(sources) ? sources : [] };
  } catch {
    result = { status: 'failed', answer: '답변을 생성하지 못했어요. 다시 시도해 주세요.', sources: [] };
  } finally {
    clearTimeout(timer);
  }
  await execute(db.from(table).update(result)
    .eq('id', row.id).eq('user_id', row.user_id)
    .eq('status', 'running').eq('attempt', row.attempt));
  return true;
}

export function startQueue(db, processNext) {
  let online = false;
  let stopped = false;
  let busy = false;
  let pending = false;
  let retryMs = 0;
  let timer;

  function schedule(delay) {
    clearTimeout(timer);
    timer = setTimeout(drain, delay);
  }

  async function drain() {
    if (stopped || busy) return;
    clearTimeout(timer);
    busy = true;
    try {
      do {
        pending = false;
        const claimed = await processNext();
        retryMs = 0;
        if (!claimed && !pending) break;
      } while (!stopped);
    } catch {
      retryMs = Math.min(300_000, retryMs * 2 || 60_000);
      console.warn('Chat queue unavailable. Retrying in %d seconds.', retryMs / 1000);
    } finally {
      busy = false;
      if (!stopped) schedule(retryMs || (online ? 300_000 : 60_000));
    }
  }

  function wake() {
    if (stopped) return;
    if (busy) pending = true;
    else if (!retryMs) void drain();
  }

  const channel = db.channel('moneyfy-chat-worker')
    .on('postgres_changes', { event: 'INSERT', schema: 'public', table }, wake)
    .subscribe((status) => {
      if (stopped) return;
      const connected = status === 'SUBSCRIBED';
      if (connected === online) return;
      online = connected;
      // Close the window between the initial claim and subscription, and
      // catch inserts missed while the socket was disconnected.
      if (online) wake();
      else if (!busy && !retryMs) schedule(60_000);
    });
  wake();
  return async () => {
    if (stopped) return;
    stopped = true;
    clearTimeout(timer);
    await db.removeChannel(channel);
  };
}
