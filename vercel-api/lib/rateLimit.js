// Fixed-window rate limiter: at most `limit` hits per key per window.
// Firestore-backed when a db is available (shared across instances),
// otherwise in-memory (per instance, best effort).
import { createHash } from 'node:crypto';

const MAX_MEMORY_KEYS = 10000;

export function createMemoryRateLimiter() {
  const windows = new Map(); // key -> {count, windowStart}

  return {
    async hit(key, limit, windowMs, nowMs) {
      let entry = windows.get(key);
      if (!entry || nowMs - entry.windowStart >= windowMs) {
        if (windows.size >= MAX_MEMORY_KEYS) windows.delete(windows.keys().next().value);
        entry = { count: 0, windowStart: nowMs };
        windows.delete(key);
        windows.set(key, entry);
      }
      if (entry.count >= limit) return { allowed: false };
      entry.count += 1;
      return { allowed: true };
    },
  };
}

export function createFirestoreRateLimiter(db, fallback = createMemoryRateLimiter()) {
  return {
    async hit(key, limit, windowMs, nowMs) {
      const ref = db.collection('rate_limits').doc(createHash('sha256').update(key).digest('hex'));
      try {
        const allowed = await db.runTransaction(async (tx) => {
          const snap = await tx.get(ref);
          const data = snap.exists ? snap.data() : null;
          const fresh = !data || nowMs - data.windowStart >= windowMs;
          const count = fresh ? 0 : data.count;
          if (count >= limit) return false;
          const windowStart = fresh ? nowMs : data.windowStart;
          tx.set(ref, {
            count: count + 1,
            windowStart,
            // Enable a Firestore TTL policy on this field to purge old docs.
            expiresAt: new Date(windowStart + windowMs),
          });
          return true;
        });
        return { allowed };
      } catch (error) {
        console.error(JSON.stringify({ event: 'rate_limit_store_error', code: error?.code ?? null }));
        return fallback.hit(key, limit, windowMs, nowMs);
      }
    },
  };
}

export function createRateLimiter(db) {
  return db ? createFirestoreRateLimiter(db) : createMemoryRateLimiter();
}
