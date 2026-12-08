// Runtime configuration. Read on every call so tests (and Vercel env changes)
// take effect without re-importing modules.

export const VERSION = '1.1.0';
export const SERVICE = 'sabi-wallet-api';

/** true => every POST must carry a valid NIP-98 header. Default: grace mode. */
export function requireNip98() {
  return (process.env.REQUIRE_NIP98 || '').trim().toLowerCase() === 'true';
}

/** Optional public origin, e.g. https://vercel-api-one-sigma.vercel.app (no /api). */
export function publicBaseUrl() {
  const value = (process.env.PUBLIC_BASE_URL || '').trim();
  return value || null;
}
