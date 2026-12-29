import { createRequire } from 'node:module';
import { resolve } from 'node:path';
import { createClient } from '@supabase/supabase-js';
import { startQueue, processOne } from './worker.mjs';

const require = createRequire(import.meta.url);
const { SUPABASE_URL, SUPABASE_SERVICE_ROLE_KEY, MONEYFY_REDDIT_DIR } = process.env;
if (!SUPABASE_URL || !SUPABASE_SERVICE_ROLE_KEY) {
  throw new Error('Set SUPABASE_URL and SUPABASE_SERVICE_ROLE_KEY on the worker host.');
}
const { answerRagChat } = require(MONEYFY_REDDIT_DIR
  ? resolve(MONEYFY_REDDIT_DIR, 'src/rag-chat.js')
  : '../../Moneyfy_Reddit/src/rag-chat.js');
if (typeof answerRagChat !== 'function') throw new Error('Missing answerRagChat handler.');
const db = createClient(SUPABASE_URL, SUPABASE_SERVICE_ROLE_KEY, {
  auth: { persistSession: false, autoRefreshToken: false, detectSessionInUrl: false },
});
const stop = startQueue(db, () => processOne(db, answerRagChat));
process.once('SIGINT', stop);
process.once('SIGTERM', stop);
