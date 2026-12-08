// Adapts Web-standard Request/Response (Vercel Node runtime) to the core handlers.
import { clientIp } from './core.js';
import { db, store, push } from './firebase.js';
import { createRateLimiter } from './rateLimit.js';

const deps = {
  store,
  push,
  rateLimiter: createRateLimiter(db),
  now: () => Date.now(),
  log: console,
};

export async function handle(coreHandler, request) {
  try {
    const headers = Object.fromEntries(request.headers);
    const { status, body } = await coreHandler({
      method: request.method,
      url: request.url,
      headers,
      rawBody: await request.text(),
      ip: clientIp(headers),
    }, deps);
    return Response.json(body, { status });
  } catch (error) {
    // Never leak error details to the client.
    console.error(JSON.stringify({ event: 'unhandled_error', name: error?.name, code: error?.code ?? null }));
    return Response.json({ error: 'internal_error' }, { status: 500 });
  }
}

/** No CORS: the native app does not need it, so no Access-Control-Allow-* headers. */
export function options() {
  return new Response(null, { status: 204 });
}
