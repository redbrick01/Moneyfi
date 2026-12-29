import test from 'node:test';
import assert from 'node:assert/strict';
import { setImmediate as flush } from 'node:timers/promises';
import { createClient } from '@supabase/supabase-js';
import { startQueue, processOne } from './worker.mjs';

function setup(t, process) {
  t.mock.timers.enable({ apis: ['setTimeout'] });
  const channel = {
    on(type, spec, wake) {
      assert.equal(type, 'postgres_changes');
      assert.deepEqual(spec, { event: 'INSERT', schema: 'public', table: 'rag_chat_requests' });
      this.wake = wake;
      return this;
    },
    subscribe(status) { this.status = status; return this; },
  };
  const stop = startQueue({
    channel: () => channel,
    async removeChannel(c) { assert.equal(c, channel); },
  }, process);
  t.after(stop);
  return {
    channel,
    stop,
    async tick(ms) { t.mock.timers.tick(ms); await flush(); },
  };
}

test('idle claims drop to one per five minutes, insert wakes immediately', async (t) => {
  let calls = 0;
  const { channel, tick } = setup(t, async () => { calls++; return false; });
  channel.status('SUBSCRIBED');
  await flush();
  const initial = calls;
  assert.ok(initial >= 1);
  await tick(299_999);
  assert.equal(calls, initial);
  await tick(1);
  assert.equal(calls, initial + 1);
  channel.wake();
  await flush();
  assert.equal(calls, initial + 2);
  channel.status('CHANNEL_ERROR');
  await tick(60_000);
  assert.equal(calls, initial + 3);
  channel.status('SUBSCRIBED');
  await flush();
  assert.equal(calls, initial + 4);
});

test('an insert during a claim cannot be lost or start a second consumer', async (t) => {
  const claim = Promise.withResolvers();
  let calls = 0;
  const { channel, stop, tick } = setup(t, async () => {
    calls++;
    if (calls === 1) return claim.promise;
    return calls === 2;
  });
  channel.wake();
  channel.wake();
  assert.equal(calls, 1);
  claim.resolve(false);
  await flush();
  assert.equal(calls, 3);
  await stop();
  channel.wake();
  await tick(600_000);
  assert.equal(calls, 3);
});

test('database failures wait longer even if new notifications arrive', async (t) => {
  let calls = 0;
  const { channel, tick } = setup(t, async () => {
    calls++;
    throw new Error('fake upstream');
  });
  await flush();
  for (const seconds of [60, 120, 240, 300, 300]) {
    const before = calls;
    channel.wake();
    await tick(seconds * 1000 - 1);
    assert.equal(calls, before);
    await tick(1);
    assert.equal(calls, before + 1);
  }
});

test('only the claimed attempt can deliver an answer, failed inference is sanitized', async () => {
  const row = {
    id: 'request', user_id: 'owner', attempt: 2, question: 'Q',
    local_history: [{ question: 'old', answer: 'reply' }],
  };
  const replies = [[row], [row], []];
  const writes = [];
  const db = createClient('https://worker.test', 'test-only', {
    auth: { persistSession: false, autoRefreshToken: false },
    global: { fetch: async (input, init) => {
      const url = new URL(input);
      if (url.pathname === '/rest/v1/rpc/claim_rag_chat_request') {
        return Response.json(replies.shift());
      }
      assert.equal(url.pathname, '/rest/v1/rag_chat_requests');
      assert.equal(init.method, 'PATCH');
      assert.deepEqual(Object.fromEntries(url.searchParams), {
        id: 'eq.request', user_id: 'eq.owner', status: 'eq.running', attempt: 'eq.2',
      });
      writes.push(JSON.parse(init.body));
      return new Response(null, { status: 204 });
    } },
  });
  let messages;
  const answer = async (input) => {
    messages = input.messages;
    return { answer: 'A', sources: [{ rank: 1 }] };
  };
  assert.equal(await processOne(db, answer), true);
  assert.deepEqual(messages.map((m) => m.content), ['old', 'reply', 'Q']);
  assert.deepEqual(writes[0], { status: 'done', answer: 'A', sources: [{ rank: 1 }] });
  assert.equal(await processOne(db, async () => { throw Error('private'); }), true);
  assert.equal(writes[1].status, 'failed');
  assert.ok(!JSON.stringify(writes[1]).includes('private'));
  assert.equal(await processOne(db, answer), false);
  assert.equal(writes.length, 2);
});
