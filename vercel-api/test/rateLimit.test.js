import { test } from 'node:test';
import assert from 'node:assert/strict';
import { createMemoryRateLimiter } from '../lib/rateLimit.js';

test('memory limiter allows `limit` hits per window, then resets', async () => {
  const rl = createMemoryRateLimiter();
  const hour = 3600_000;
  for (let i = 0; i < 3; i++) assert.equal((await rl.hit('k', 3, hour, 0)).allowed, true);
  assert.equal((await rl.hit('k', 3, hour, 10)).allowed, false);
  assert.equal((await rl.hit('other', 3, hour, 10)).allowed, true);
  assert.equal((await rl.hit('k', 3, hour, hour)).allowed, true);
});
